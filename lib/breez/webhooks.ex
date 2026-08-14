defmodule Breez.Webhooks do
  @moduledoc """
  Transforms Breez SDK callbacks into events.

  The app receives SDK callbacks and passes them here for event translation.
  This module provides a consistent interface for handling various callback types.

  ## Callback Types

  - `:invoice_paid` - Lightning invoice was paid
  - `:payment_sent` - Outgoing Lightning payment completed
  - `:liquid_tx_confirmed` - Liquid transaction confirmed
  - `:swap_completed` - Swap operation completed
  - `:swap_failed` - Swap operation failed

  ## Usage

      # In your app's SDK callback handler
      def handle_info({:breez_callback, raw_callback}, state) do
        {:ok, events} = Breez.Webhooks.handle_callback(raw_callback, DateTime.utc_now())

        Enum.each(events, fn
          %Breez.Events.DepositConfirmed{} = event ->
            MyApp.Credits.process_deposit(event)
          _other ->
            :ok
        end)

        {:noreply, state}
      end
  """

  alias Breez.Events.{
    DepositConfirmed,
    DepositReceived,
    SwapCompleted,
    SwapFailed,
    WithdrawalConfirmed
  }

  require Logger

  @type callback :: map()

  # --- Callback Handling ---

  @doc """
  Transforms an SDK callback into events.

  ## Parameters
  - `callback` - Raw callback from Breez SDK
  - `timestamp` - Current timestamp

  ## Returns
  - `{:ok, [events]}`

  ## Examples

      iex> callback = %{type: :invoice_paid, payment_hash: "abc123", amount_sats: 100_000}
      iex> {:ok, [event]} = Breez.Webhooks.handle_callback(callback, DateTime.utc_now())
      iex> event.__struct__
      Breez.Events.DepositConfirmed
  """
  @spec handle_callback(callback(), DateTime.t()) :: {:ok, [struct()]} | {:error, atom()}
  def handle_callback(callback, timestamp) do
    case validate_callback(callback) do
      :ok ->
        result = do_handle_callback(callback, timestamp)

        :telemetry.execute(
          [:breez, :webhooks, :callback_processed],
          %{},
          %{type: Map.get(callback, :type)}
        )

        result

      {:error, _reason} = err ->
        err
    end
  end

  defp do_handle_callback(%{type: :invoice_paid} = callback, timestamp) do
    {:ok,
     [
       %DepositConfirmed{
         payment_hash: callback.payment_hash,
         amount_sats: callback.amount_sats,
         channel: :lightning,
         confirmations: 1,
         fee_sats: Map.get(callback, :fee_sats),
         timestamp: timestamp,
         version: 1
       }
     ]}
  end

  defp do_handle_callback(%{type: :invoice_received} = callback, timestamp) do
    {:ok,
     [
       %DepositReceived{
         payment_hash: callback.payment_hash,
         amount_sats: callback.amount_sats,
         channel: :lightning,
         timestamp: timestamp,
         version: 1
       }
     ]}
  end

  defp do_handle_callback(%{type: :payment_sent} = callback, timestamp) do
    {:ok,
     [
       %WithdrawalConfirmed{
         payment_hash: callback.payment_hash,
         amount_sats: callback.amount_sats,
         fee_sats: callback.fee_sats,
         channel: :lightning,
         timestamp: timestamp,
         version: 1
       }
     ]}
  end

  defp do_handle_callback(%{type: :liquid_tx_confirmed} = callback, timestamp) do
    event_module = if callback.incoming, do: DepositConfirmed, else: WithdrawalConfirmed

    base_fields = %{
      payment_hash: callback.txid,
      amount_sats: callback.amount_sats,
      channel: :liquid,
      timestamp: timestamp,
      version: 1
    }

    event =
      if callback.incoming do
        struct(
          event_module,
          Map.merge(base_fields, %{
            confirmations: Map.get(callback, :confirmations, 1),
            fee_sats: Map.get(callback, :fee_sats)
          })
        )
      else
        struct(
          event_module,
          Map.merge(base_fields, %{
            fee_sats: Map.get(callback, :fee_sats, 0)
          })
        )
      end

    {:ok, [event]}
  end

  defp do_handle_callback(%{type: :liquid_tx_received} = callback, timestamp) do
    {:ok,
     [
       %DepositReceived{
         payment_hash: callback.txid,
         amount_sats: callback.amount_sats,
         channel: :liquid,
         timestamp: timestamp,
         version: 1
       }
     ]}
  end

  defp do_handle_callback(%{type: :onchain_tx_confirmed} = callback, timestamp) do
    event_module = if callback.incoming, do: DepositConfirmed, else: WithdrawalConfirmed

    base_fields = %{
      payment_hash: callback.txid,
      amount_sats: callback.amount_sats,
      channel: :onchain,
      timestamp: timestamp,
      version: 1
    }

    event =
      if callback.incoming do
        struct(
          event_module,
          Map.merge(base_fields, %{
            confirmations: Map.get(callback, :confirmations, 1),
            fee_sats: Map.get(callback, :fee_sats)
          })
        )
      else
        struct(
          event_module,
          Map.merge(base_fields, %{
            fee_sats: Map.get(callback, :fee_sats, 0)
          })
        )
      end

    {:ok, [event]}
  end

  defp do_handle_callback(%{type: :swap_completed} = callback, timestamp) do
    {:ok,
     [
       %SwapCompleted{
         swap_id: callback.swap_id,
         from_channel: callback.from_channel,
         to_channel: callback.to_channel,
         sent_amount: callback.sent_amount,
         received_amount: callback.received_amount,
         fee_sats: callback.fee_sats,
         timestamp: timestamp,
         version: 1
       }
     ]}
  end

  defp do_handle_callback(%{type: :swap_failed} = callback, timestamp) do
    {:ok,
     [
       %SwapFailed{
         swap_id: callback.swap_id,
         reason: normalize_swap_reason(callback.reason),
         timestamp: timestamp,
         version: 1
       }
     ]}
  end

  defp do_handle_callback(_unknown, _timestamp) do
    {:ok, []}
  end

  # --- Batch Processing ---

  @doc """
  Processes multiple callbacks in order.

  ## Parameters
  - `callbacks` - List of raw callbacks
  - `timestamp` - Current timestamp

  ## Returns
  - `{:ok, [all_events]}`
  """
  @spec handle_callbacks([callback()], DateTime.t()) :: {:ok, [struct()]}
  def handle_callbacks(callbacks, timestamp) when is_list(callbacks) do
    events =
      callbacks
      |> Enum.flat_map(fn callback ->
        case safe_handle_callback(callback, timestamp) do
          {:ok, events} ->
            events

          {:error, reason} ->
            Logger.warning("Webhooks: skipping invalid callback, reason=#{inspect(reason)}")
            []
        end
      end)

    {:ok, events}
  end

  # Validation is meant to make crashes impossible; this is the
  # belt-and-braces backstop of the module's never-crash contract.
  defp safe_handle_callback(callback, timestamp) do
    handle_callback(callback, timestamp)
  rescue
    e -> {:error, {:malformed_callback, Exception.message(e)}}
  end

  # --- Callback Validation ---

  @doc """
  Validates a callback structure.

  ## Returns
  - `:ok` - Valid callback
  - `{:error, reason}` - Invalid callback
  """
  @spec validate_callback(callback()) :: :ok | {:error, atom()}
  def validate_callback(%{type: :invoice_paid} = callback) do
    hash = Map.get(callback, :payment_hash)
    amount = Map.get(callback, :amount_sats)

    cond do
      is_nil(hash) -> {:error, :missing_payment_hash}
      not is_binary(hash) -> {:error, :invalid_payment_hash}
      is_nil(amount) -> {:error, :missing_amount}
      not is_integer(amount) -> {:error, :invalid_amount}
      amount < 0 -> {:error, :negative_amount}
      true -> :ok
    end
  end

  def validate_callback(%{type: :invoice_received} = callback) do
    hash = Map.get(callback, :payment_hash)
    amount = Map.get(callback, :amount_sats)

    cond do
      is_nil(hash) -> {:error, :missing_payment_hash}
      not is_binary(hash) -> {:error, :invalid_payment_hash}
      not is_integer(amount) -> {:error, :invalid_amount}
      amount < 0 -> {:error, :negative_amount}
      true -> :ok
    end
  end

  def validate_callback(%{type: :payment_sent} = callback) do
    hash = Map.get(callback, :payment_hash)
    amount = Map.get(callback, :amount_sats)
    fee = Map.get(callback, :fee_sats)

    cond do
      is_nil(hash) -> {:error, :missing_payment_hash}
      not is_binary(hash) -> {:error, :invalid_payment_hash}
      is_nil(amount) -> {:error, :missing_amount}
      not is_integer(amount) or amount < 0 -> {:error, :invalid_amount}
      is_nil(fee) -> {:error, :missing_fee}
      not is_integer(fee) or fee < 0 -> {:error, :invalid_fee}
      true -> :ok
    end
  end

  def validate_callback(%{type: type} = callback)
      when type in [:liquid_tx_confirmed, :onchain_tx_confirmed] do
    txid = Map.get(callback, :txid)
    amount = Map.get(callback, :amount_sats)
    incoming = Map.get(callback, :incoming)

    cond do
      is_nil(txid) -> {:error, :missing_txid}
      not is_binary(txid) -> {:error, :invalid_txid}
      is_nil(amount) -> {:error, :missing_amount}
      not is_integer(amount) or amount < 0 -> {:error, :invalid_amount}
      not is_boolean(incoming) -> {:error, :invalid_direction}
      true -> :ok
    end
  end

  def validate_callback(%{type: :liquid_tx_received} = callback) do
    txid = Map.get(callback, :txid)
    amount = Map.get(callback, :amount_sats)

    cond do
      is_nil(txid) -> {:error, :missing_txid}
      not is_binary(txid) -> {:error, :invalid_txid}
      is_nil(amount) -> {:error, :missing_amount}
      not is_integer(amount) or amount < 0 -> {:error, :invalid_amount}
      true -> :ok
    end
  end

  def validate_callback(%{type: :swap_completed} = callback) do
    swap_id = Map.get(callback, :swap_id)

    cond do
      is_nil(swap_id) -> {:error, :missing_swap_id}
      not is_binary(swap_id) -> {:error, :invalid_swap_id}
      not Map.has_key?(callback, :from_channel) -> {:error, :missing_from_channel}
      not Map.has_key?(callback, :to_channel) -> {:error, :missing_to_channel}
      true -> :ok
    end
  end

  def validate_callback(%{type: :swap_failed} = callback) do
    cond do
      not Map.has_key?(callback, :swap_id) -> {:error, :missing_swap_id}
      not Map.has_key?(callback, :reason) -> {:error, :missing_reason}
      true -> :ok
    end
  end

  # Types without a dedicated handler land in the {:ok, []} catch-all
  # of the handler — no fields to validate.
  def validate_callback(%{type: type}) when is_atom(type), do: :ok
  def validate_callback(%{type: _}), do: {:error, :invalid_type}
  def validate_callback(_), do: {:error, :missing_type}

  # --- Helpers ---

  @doc """
  Returns list of supported callback types.
  """
  @spec supported_types() :: [atom()]
  def supported_types do
    [
      :invoice_paid,
      :invoice_received,
      :payment_sent,
      :liquid_tx_confirmed,
      :liquid_tx_received,
      :onchain_tx_confirmed,
      :swap_completed,
      :swap_failed
    ]
  end

  defp normalize_swap_reason(:no_liquidity), do: :insufficient_liquidity
  defp normalize_swap_reason(:quote_expired), do: :expired
  defp normalize_swap_reason(reason) when is_atom(reason), do: reason
  defp normalize_swap_reason(_reason), do: :unknown_error
end
