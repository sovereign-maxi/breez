defmodule Breez.Swap do
  @moduledoc """
  Swap operations between Lightning, Liquid, and on-chain.

  Stateless handlers for getting swap quotes and executing swaps.
  Pass SDK instance via context.

  ## Handler Pattern

  All functions follow the handler pattern:

      @spec handle(input_event, sdk) :: {:ok, [output_event]} | {:error, reason, [output_event]}

  ## Supported Swap Directions

  - Lightning <-> Liquid
  - Lightning <-> On-chain
  - Liquid <-> On-chain

  ## Usage

      # Get a swap quote
      event = %Breez.Events.SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: 100_000,
        timestamp: DateTime.utc_now()
      }

      case Breez.Swap.get_quote(event, sdk) do
        {:ok, [quote]} ->
          # Execute the swap
          Breez.Swap.execute(quote, sdk)
        {:error, reason, _} ->
          handle_error(reason)
      end
  """

  alias Breez.Events.{
    SwapCompleted,
    SwapFailed,
    SwapInitiated,
    SwapQuoteReceived,
    SwapRequested
  }

  @supported_channels [:lightning, :liquid, :onchain]

  # --- Swap Quote ---

  @doc """
  Gets a swap quote.

  ## Parameters
  - `event` - SwapRequested event
  - `sdk` - Breez SDK instance

  ## Returns
  - `{:ok, [SwapQuoteReceived]}`
  - `{:error, reason, []}` with reason: :same_channel | :unsupported_direction | :invalid_amount

  ## Examples

      iex> event = %Breez.Events.SwapRequested{
      ...>   from_channel: :lightning,
      ...>   to_channel: :liquid,
      ...>   amount_sats: 100_000,
      ...>   timestamp: DateTime.utc_now()
      ...> }
      iex> {:ok, [quote]} = Breez.Swap.get_quote(event, sdk)
      iex> quote.fee_sats > 0
      true
  """
  @spec get_quote(SwapRequested.t(), term()) ::
          {:ok, [SwapQuoteReceived.t()]} | {:error, term(), []}
  def get_quote(%SwapRequested{} = event, sdk) do
    cond do
      event.from_channel == event.to_channel ->
        {:error, :same_channel, []}

      not supported?(event.from_channel, event.to_channel) ->
        {:error, :unsupported_direction, []}

      not valid_amount?(event.amount_sats) ->
        {:error, :invalid_amount, []}

      true ->
        do_get_quote(event, sdk)
    end
  end

  @max_swap_sats 21_000_000 * 100_000_000

  defp valid_amount?(amount) when is_integer(amount) and amount > 0 and amount <= @max_swap_sats,
    do: true

  defp valid_amount?(_), do: false

  defp do_get_quote(event, sdk) do
    case sdk_get_swap_quote(sdk, event.from_channel, event.to_channel, event.amount_sats) do
      {:ok, quote} ->
        case check_quote_plausibility(quote, event.amount_sats) do
          :ok ->
            {:ok,
             [
               %SwapQuoteReceived{
                 from_channel: event.from_channel,
                 to_channel: event.to_channel,
                 send_amount: event.amount_sats,
                 receive_amount: quote.receive_amount,
                 fee_sats: quote.fee_sats,
                 expires_at: quote.expires_at,
                 quote_id: quote.id,
                 timestamp: event.timestamp,
                 version: 1
               }
             ]}

          {:error, reason} ->
            {:error, reason, []}
        end

      {:error, reason} ->
        {:error, reason, []}
    end
  end

  # A sats-for-sats channel swap can never yield more than is sent,
  # and its fee can't be negative. A quote outside those bounds is
  # the SDK misreporting — refuse it before anyone executes on it.
  defp check_quote_plausibility(quote, send_amount) do
    cond do
      not is_integer(quote.receive_amount) or quote.receive_amount <= 0 ->
        {:error, :invalid_sdk_response}

      quote.receive_amount > send_amount ->
        {:error, :invalid_sdk_response}

      not is_integer(quote.fee_sats) or quote.fee_sats < 0 ->
        {:error, :invalid_sdk_response}

      quote.receive_amount + quote.fee_sats > send_amount ->
        {:error, :invalid_sdk_response}

      true ->
        :ok
    end
  end

  # --- Swap Execution ---

  @doc """
  Executes a swap using a quote.

  ## Parameters
  - `quote_event` - SwapQuoteReceived event (from get_quote)
  - `sdk` - Breez SDK instance

  ## Returns
  - `{:ok, [SwapInitiated]}`
  - `{:error, reason, [SwapFailed]}`

  ## Examples

      iex> quote = %Breez.Events.SwapQuoteReceived{
      ...>   from_channel: :lightning,
      ...>   to_channel: :liquid,
      ...>   send_amount: 100_000,
      ...>   receive_amount: 99_000,
      ...>   fee_sats: 1000,
      ...>   expires_at: DateTime.add(DateTime.utc_now(), 600, :second),
      ...>   quote_id: "quote_123",
      ...>   timestamp: DateTime.utc_now()
      ...> }
      iex> {:ok, [swap]} = Breez.Swap.execute(quote, sdk)
      iex> swap.swap_id != nil
      true
  """
  @spec execute(SwapQuoteReceived.t(), term()) ::
          {:ok, [SwapInitiated.t()]} | {:error, term(), [SwapFailed.t()]}
  def execute(%SwapQuoteReceived{} = quote, sdk) do
    now = DateTime.utc_now()

    if DateTime.compare(now, quote.expires_at) == :gt do
      {:error, :expired,
       [
         %SwapFailed{
           swap_id: nil,
           reason: :expired,
           timestamp: now,
           version: 1
         }
       ]}
    else
      do_execute_swap(quote, sdk, now)
    end
  end

  defp do_execute_swap(quote, sdk, now) do
    case sdk_execute_swap(sdk, quote.quote_id) do
      {:ok, result} ->
        {:ok,
         [
           %SwapInitiated{
             swap_id: result.swap_id,
             from_channel: quote.from_channel,
             to_channel: quote.to_channel,
             send_amount: quote.send_amount,
             fee_sats: quote.fee_sats,
             timestamp: now,
             version: 1
           }
         ]}

      {:error, reason} ->
        {:error, reason,
         [
           %SwapFailed{
             swap_id: nil,
             reason: normalize_swap_error(reason),
             timestamp: now,
             version: 1
           }
         ]}
    end
  end

  # --- Swap Status ---

  @doc """
  Checks the status of a swap.

  ## Parameters
  - `swap_id` - The swap ID to check
  - `sdk` - Breez SDK instance

  ## Returns
  - `{:ok, [SwapCompleted]}` - Swap completed
  - `{:ok, [SwapFailed]}` - Swap failed
  - `{:ok, []}` - Swap still pending
  - `{:error, reason, []}` - Error checking status
  """
  @spec check_status(String.t(), term()) ::
          {:ok, [SwapCompleted.t() | SwapFailed.t()]} | {:error, term(), []}
  def check_status(swap_id, sdk) do
    case sdk_check_swap_status(sdk, swap_id) do
      {:ok, %{status: :completed} = result} ->
        {:ok,
         [
           %SwapCompleted{
             swap_id: swap_id,
             from_channel: result.from_channel,
             to_channel: result.to_channel,
             sent_amount: result.sent_amount,
             received_amount: result.received_amount,
             fee_sats: result.fee_sats,
             timestamp: DateTime.utc_now(),
             version: 1
           }
         ]}

      {:ok, %{status: :failed, reason: reason}} ->
        {:ok,
         [
           %SwapFailed{
             swap_id: swap_id,
             reason: reason,
             timestamp: DateTime.utc_now(),
             version: 1
           }
         ]}

      {:ok, %{status: :pending}} ->
        {:ok, []}

      {:error, reason} ->
        {:error, reason, []}
    end
  end

  # --- Supported Directions ---

  @doc """
  Returns list of supported swap directions.
  """
  @spec supported_swaps() :: [{atom(), atom()}]
  def supported_swaps do
    [
      {:lightning, :liquid},
      {:liquid, :lightning},
      {:lightning, :onchain},
      {:onchain, :lightning},
      {:liquid, :onchain},
      {:onchain, :liquid}
    ]
  end

  @doc """
  Checks if a swap direction is supported.

  ## Examples

      iex> Breez.Swap.supported?(:lightning, :liquid)
      true

      iex> Breez.Swap.supported?(:lightning, :lightning)
      false
  """
  @spec supported?(atom(), atom()) :: boolean()
  def supported?(from, to) when from in @supported_channels and to in @supported_channels do
    {from, to} in supported_swaps()
  end

  def supported?(_, _), do: false

  @doc """
  Returns list of supported channels.
  """
  @spec supported_channels() :: [atom()]
  def supported_channels, do: @supported_channels

  # --- Fee Estimation ---

  @doc """
  Estimates swap fee as a percentage.

  This is a rough estimate. Use get_quote for accurate fees.

  ## Returns
  Fee percentage as a Decimal (e.g., 0.01 for 1%)
  """
  @spec estimate_fee_percent(atom(), atom()) :: Decimal.t()
  def estimate_fee_percent(from, to) do
    cond do
      from == :lightning and to == :liquid -> Decimal.new("0.005")
      from == :liquid and to == :lightning -> Decimal.new("0.005")
      from == :onchain or to == :onchain -> Decimal.new("0.01")
      true -> Decimal.new("0.01")
    end
  end

  # --- SDK Wrappers ---

  defp sdk_get_swap_quote(sdk, from, to, amount_sats) do
    result =
      cond do
        is_map(sdk) && Map.has_key?(sdk, :get_swap_quote) ->
          sdk.get_swap_quote.(from, to, amount_sats)

        is_atom(sdk) && function_exported?(sdk, :get_swap_quote, 3) ->
          sdk.get_swap_quote(from, to, amount_sats)

        true ->
          {:error, :sdk_not_configured}
      end

    validate_sdk_quote_result(result)
  end

  defp validate_sdk_quote_result({:ok, %{id: id, receive_amount: r, fee_sats: f} = quote})
       when is_binary(id) and is_integer(r) and is_integer(f),
       do: {:ok, quote}

  defp validate_sdk_quote_result({:error, _} = err), do: err
  defp validate_sdk_quote_result(_), do: {:error, :invalid_sdk_response}

  defp sdk_execute_swap(sdk, quote_id) do
    result =
      cond do
        is_map(sdk) && Map.has_key?(sdk, :execute_swap) ->
          sdk.execute_swap.(quote_id)

        is_atom(sdk) && function_exported?(sdk, :execute_swap, 1) ->
          sdk.execute_swap(quote_id)

        true ->
          {:error, :sdk_not_configured}
      end

    validate_sdk_swap_result(result)
  end

  defp validate_sdk_swap_result({:ok, %{swap_id: id} = result}) when is_binary(id),
    do: {:ok, result}

  defp validate_sdk_swap_result({:error, _} = err), do: err
  defp validate_sdk_swap_result(_), do: {:error, :invalid_sdk_response}

  defp sdk_check_swap_status(sdk, swap_id) do
    cond do
      is_map(sdk) && Map.has_key?(sdk, :check_swap_status) ->
        sdk.check_swap_status.(swap_id)

      is_atom(sdk) && function_exported?(sdk, :check_swap_status, 1) ->
        sdk.check_swap_status(swap_id)

      true ->
        {:error, :sdk_not_configured}
    end
  end

  # --- Error Normalization ---

  defp normalize_swap_error(:no_liquidity), do: :insufficient_liquidity
  defp normalize_swap_error(:quote_expired), do: :expired
  defp normalize_swap_error(:swap_rejected), do: :rejected
  defp normalize_swap_error(:timeout), do: :timeout
  defp normalize_swap_error(other) when is_atom(other), do: other
  defp normalize_swap_error(other) when is_binary(other), do: :sdk_error
  defp normalize_swap_error(_other), do: :unknown_error
end
