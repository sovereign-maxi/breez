defmodule Breez.Lightning do
  @moduledoc """
  Lightning Network operations.

  Stateless handlers for creating invoices and sending payments.
  Pass SDK instance via context.

  ## Handler Pattern

  All functions follow the handler pattern:

      @spec handle(input_event, sdk) :: {:ok, [output_event]} | {:error, reason, [output_event]}

  ## Usage

      event = %Breez.Events.InvoiceRequested{
        amount_sats: 100_000,
        description: "Deposit",
        timestamp: DateTime.utc_now()
      }

      case Breez.Lightning.create_invoice(event, sdk) do
        {:ok, [invoice_created]} -> invoice_created.bolt11
        {:error, reason, _} -> handle_error(reason)
      end
  """

  alias Breez.Events.{
    InvoiceCreated,
    InvoiceCreationFailed,
    InvoiceRequested,
    PaymentFailed,
    PaymentRequested,
    PaymentSent
  }

  alias Breez.Invoice.Parser

  @default_expiry 3600
  @default_max_fee_sats 1000

  # --- Invoice Creation ---

  @doc """
  Creates a Lightning invoice.

  ## Parameters
  - `event` - InvoiceRequested event
  - `sdk` - Breez SDK instance (from app)

  ## Returns
  - `{:ok, [InvoiceCreated]}`
  - `{:error, reason, [InvoiceCreationFailed]}`

  ## Examples

      iex> event = %Breez.Events.InvoiceRequested{
      ...>   amount_sats: 100_000,
      ...>   description: "Test",
      ...>   timestamp: DateTime.utc_now()
      ...> }
      iex> {:ok, [invoice]} = Breez.Lightning.create_invoice(event, sdk)
      iex> invoice.amount_sats
      100_000
  """
  @spec create_invoice(InvoiceRequested.t(), term()) ::
          {:ok, [InvoiceCreated.t()]} | {:error, term(), [InvoiceCreationFailed.t()]}
  def create_invoice(%InvoiceRequested{} = event, sdk) do
    case validate_invoice_request(event) do
      :ok ->
        do_create_invoice(event, sdk)

      {:error, reason} ->
        {:error, reason,
         [
           %InvoiceCreationFailed{
             amount_sats: event.amount_sats,
             reason: reason,
             timestamp: event.timestamp,
             version: 1
           }
         ]}
    end
  end

  defp validate_invoice_request(%InvoiceRequested{amount_sats: nil}) do
    {:error, :invalid_amount}
  end

  defp validate_invoice_request(%InvoiceRequested{amount_sats: amount})
       when not is_integer(amount) do
    {:error, :invalid_amount}
  end

  defp validate_invoice_request(%InvoiceRequested{amount_sats: amount}) when amount <= 0 do
    {:error, :invalid_amount}
  end

  defp validate_invoice_request(%InvoiceRequested{amount_sats: amount})
       when amount > 21_000_000 * 100_000_000 do
    {:error, :amount_too_large}
  end

  defp validate_invoice_request(_), do: :ok

  defp do_create_invoice(event, sdk) do
    expiry = event.expiry_seconds || @default_expiry
    description = event.description || "Payment"

    case sdk_create_invoice(sdk, event.amount_sats, description, expiry) do
      {:ok, invoice} ->
        :telemetry.execute(
          [:breez, :lightning, :invoice_created],
          %{amount_sats: event.amount_sats},
          %{}
        )

        {:ok,
         [
           %InvoiceCreated{
             bolt11: invoice.bolt11,
             payment_hash: invoice.payment_hash,
             amount_sats: event.amount_sats,
             expires_at: DateTime.add(event.timestamp, expiry, :second),
             pubkey_hash: event.pubkey_hash,
             reference: event.reference,
             timestamp: event.timestamp,
             version: 1
           }
         ]}

      {:error, reason} ->
        {:error, reason,
         [
           %InvoiceCreationFailed{
             amount_sats: event.amount_sats,
             reason: normalize_error(reason),
             timestamp: event.timestamp,
             version: 1
           }
         ]}
    end
  end

  # --- Payment ---

  @doc """
  Pays a Lightning invoice.

  ## Parameters
  - `event` - PaymentRequested event
  - `sdk` - Breez SDK instance

  ## Returns
  - `{:ok, [PaymentSent]}`
  - `{:error, reason, [PaymentFailed]}`

  ## Examples

      iex> event = %Breez.Events.PaymentRequested{
      ...>   bolt11: "lnbc100n1...",
      ...>   max_fee_sats: 100,
      ...>   timestamp: DateTime.utc_now()
      ...> }
      iex> {:ok, [payment]} = Breez.Lightning.pay_invoice(event, sdk)
      iex> payment.preimage != nil
      true
  """
  @spec pay_invoice(PaymentRequested.t(), term()) ::
          {:ok, [PaymentSent.t()]} | {:error, term(), [PaymentFailed.t()]}
  def pay_invoice(%PaymentRequested{} = event, sdk) do
    with :ok <- validate_payment_request(event),
         {:ok, parsed} <- Parser.parse(event.bolt11),
         :ok <- check_not_expired(parsed) do
      do_pay_invoice(event, sdk)
    else
      {:error, reason} ->
        {:error, reason,
         [
           %PaymentFailed{
             payment_hash: safe_extract_payment_hash(event.bolt11),
             reason: normalize_error(reason),
             timestamp: event.timestamp,
             version: 1
           }
         ]}
    end
  end

  # Paying an expired invoice strands funds in a failed route —
  # refuse at the boundary rather than letting the SDK discover it.
  defp check_not_expired(parsed) do
    if Parser.expired?(parsed), do: {:error, :expired}, else: :ok
  end

  defp validate_payment_request(%PaymentRequested{bolt11: nil}) do
    {:error, :missing_invoice}
  end

  defp validate_payment_request(%PaymentRequested{bolt11: ""}) do
    {:error, :empty_invoice}
  end

  defp validate_payment_request(_), do: :ok

  defp do_pay_invoice(event, sdk) do
    payment_hash = safe_extract_payment_hash(event.bolt11)
    max_fee = event.max_fee_sats || @default_max_fee_sats

    case sdk_pay_invoice(sdk, event.bolt11, max_fee) do
      {:ok, result} ->
        if receipt_consistent?(result) do
          :telemetry.execute(
            [:breez, :lightning, :payment_sent],
            %{amount_sats: result.amount_sats, fee_sats: result.fee_sats},
            %{}
          )

          {:ok,
           [
             %PaymentSent{
               payment_hash: result.payment_hash,
               preimage: result.preimage,
               amount_sats: result.amount_sats,
               fee_sats: result.fee_sats,
               timestamp: event.timestamp,
               version: 1
             }
           ]}
        else
          # The SDK claims success but the preimage does not open the
          # payment hash — a receipt that proves nothing. Report a
          # failure so the consumer reconciles instead of booking an
          # unverifiable payment.
          {:error, :invalid_sdk_response,
           [
             %PaymentFailed{
               payment_hash: payment_hash,
               reason: :invalid_sdk_response,
               timestamp: event.timestamp,
               version: 1
             }
           ]}
        end

      {:error, reason} ->
        :telemetry.execute(
          [:breez, :lightning, :payment_failed],
          %{},
          %{reason: normalize_error(reason)}
        )

        {:error, reason,
         [
           %PaymentFailed{
             payment_hash: payment_hash,
             reason: normalize_error(reason),
             timestamp: event.timestamp,
             version: 1
           }
         ]}
    end
  end

  defp safe_extract_payment_hash(bolt11) when is_binary(bolt11) do
    case Parser.payment_hash(bolt11) do
      {:ok, hash} -> hash
      _ -> nil
    end
  end

  defp safe_extract_payment_hash(_), do: nil

  # The Lightning receipt property: sha256(preimage) must equal the
  # payment hash. Anything else is an SDK reporting a payment it
  # cannot prove.
  defp receipt_consistent?(%{preimage: preimage, payment_hash: payment_hash}) do
    with {:ok, pre} <- Base.decode16(preimage, case: :mixed),
         {:ok, hash} <- Base.decode16(payment_hash, case: :mixed),
         true <- byte_size(pre) == 32 and byte_size(hash) == 32 do
      :crypto.hash(:sha256, pre) == hash
    else
      _ -> false
    end
  end

  # --- SDK Wrappers ---

  defp sdk_create_invoice(sdk, amount_sats, description, expiry) do
    result =
      cond do
        is_map(sdk) && Map.has_key?(sdk, :create_invoice) ->
          sdk.create_invoice.(amount_sats, description, expiry)

        is_atom(sdk) && function_exported?(sdk, :create_invoice, 3) ->
          sdk.create_invoice(amount_sats, description, expiry)

        true ->
          {:error, :sdk_not_configured}
      end

    validate_sdk_invoice_result(result)
  end

  defp validate_sdk_invoice_result({:ok, %{bolt11: b, payment_hash: h} = invoice})
       when is_binary(b) and is_binary(h),
       do: {:ok, invoice}

  defp validate_sdk_invoice_result({:error, _} = err), do: err
  defp validate_sdk_invoice_result(_), do: {:error, :invalid_sdk_response}

  defp sdk_pay_invoice(sdk, bolt11, max_fee_sats) do
    result =
      cond do
        is_map(sdk) && Map.has_key?(sdk, :pay_invoice) ->
          sdk.pay_invoice.(bolt11, max_fee_sats)

        is_atom(sdk) && function_exported?(sdk, :pay_invoice, 2) ->
          sdk.pay_invoice(bolt11, max_fee_sats)

        true ->
          {:error, :sdk_not_configured}
      end

    validate_sdk_payment_result(result)
  end

  defp validate_sdk_payment_result({:ok, %{payment_hash: h, preimage: p, amount_sats: a, fee_sats: f} = result})
       when is_binary(h) and is_binary(p) and is_integer(a) and is_integer(f),
       do: {:ok, result}

  defp validate_sdk_payment_result({:error, _} = err), do: err
  defp validate_sdk_payment_result(_), do: {:error, :invalid_sdk_response}

  # --- Error Normalization ---

  defp normalize_error(:route_not_found), do: :no_route
  defp normalize_error(:insufficient_funds), do: :insufficient_balance
  defp normalize_error(:payment_timeout), do: :timeout
  defp normalize_error(:invoice_expired), do: :expired
  defp normalize_error(:channel_not_ready), do: :channel_not_ready
  defp normalize_error(other) when is_atom(other), do: other
  defp normalize_error(other) when is_binary(other), do: :sdk_error
  defp normalize_error(_other), do: :unknown_error
end
