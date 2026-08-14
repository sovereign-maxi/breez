defmodule Breez.Liquid do
  @moduledoc """
  Liquid Network operations (L-BTC and USDT).

  Stateless handlers for creating addresses and sending USDT.
  Pass SDK instance via context.

  ## Handler Pattern

  All functions follow the handler pattern:

      @spec handle(input_event, sdk) :: {:ok, [output_event]} | {:error, reason, [output_event]}

  ## Supported Assets

  - `:lbtc` - Liquid Bitcoin
  - `:usdt` - Tether USD on Liquid

  ## Usage

      event = %Breez.Events.AddressRequested{
        asset: :usdt,
        timestamp: DateTime.utc_now()
      }

      case Breez.Liquid.create_address(event, sdk) do
        {:ok, [address_created]} -> address_created.address
        {:error, reason, _} -> handle_error(reason)
      end
  """

  alias Breez.Events.{
    AddressCreated,
    AddressCreationFailed,
    AddressRequested,
    SendFailed,
    SendUsdtRequested,
    UsdtSent
  }

  @address_expiry_hours 24
  @supported_assets [:lbtc, :usdt]
  @supported_fee_rates [:low, :normal, :high]
  @default_max_usdt_send Decimal.new("1000000")

  # --- Address Creation ---

  @doc """
  Creates a Liquid address for receiving funds.

  ## Parameters
  - `event` - AddressRequested event
  - `sdk` - Breez SDK instance

  ## Returns
  - `{:ok, [AddressCreated]}`
  - `{:error, reason, [AddressCreationFailed]}`

  ## Examples

      iex> event = %Breez.Events.AddressRequested{
      ...>   asset: :usdt,
      ...>   timestamp: DateTime.utc_now()
      ...> }
      iex> {:ok, [address]} = Breez.Liquid.create_address(event, sdk)
      iex> String.starts_with?(address.address, "VJL") or String.starts_with?(address.address, "ex1")
      true
  """
  @spec create_address(AddressRequested.t(), term()) ::
          {:ok, [AddressCreated.t()]} | {:error, term(), [AddressCreationFailed.t()]}
  def create_address(%AddressRequested{} = event, sdk) do
    case validate_address_request(event) do
      :ok ->
        do_create_address(event, sdk)

      {:error, reason} ->
        {:error, reason,
         [
           %AddressCreationFailed{
             asset: event.asset,
             reason: reason,
             timestamp: event.timestamp,
             version: 1
           }
         ]}
    end
  end

  defp validate_address_request(%AddressRequested{asset: nil}) do
    {:error, :missing_asset}
  end

  defp validate_address_request(%AddressRequested{asset: asset})
       when asset not in @supported_assets do
    {:error, :unsupported_asset}
  end

  defp validate_address_request(_), do: :ok

  defp do_create_address(event, sdk) do
    case sdk_create_address(sdk, event.asset) do
      {:ok, address} ->
        {:ok,
         [
           %AddressCreated{
             address: address,
             asset: event.asset,
             pubkey_hash: event.pubkey_hash,
             expires_at: DateTime.add(event.timestamp, @address_expiry_hours * 3600, :second),
             timestamp: event.timestamp,
             version: 1
           }
         ]}

      {:error, reason} ->
        {:error, reason,
         [
           %AddressCreationFailed{
             asset: event.asset,
             reason: normalize_error(reason),
             timestamp: event.timestamp,
             version: 1
           }
         ]}
    end
  end

  # --- Send USDT ---

  @doc """
  Sends USDT to a Liquid address.

  ## Parameters
  - `event` - SendUsdtRequested event
  - `sdk` - Breez SDK instance
  - `opts` - optional overrides:
    - `:max_usdt_send` - Decimal cap on a single send (default: 1,000,000)

  ## Returns
  - `{:ok, [UsdtSent]}`
  - `{:error, reason, [SendFailed]}`

  ## Examples

      iex> event = %Breez.Events.SendUsdtRequested{
      ...>   address: "VJL...",
      ...>   amount: Decimal.new("100.00"),
      ...>   fee_rate: :normal,
      ...>   timestamp: DateTime.utc_now()
      ...> }
      iex> {:ok, [sent]} = Breez.Liquid.send_usdt(event, sdk)
      iex> sent.txid != nil
      true
  """
  @spec send_usdt(SendUsdtRequested.t(), term(), keyword()) ::
          {:ok, [UsdtSent.t()]} | {:error, term(), [SendFailed.t()]}
  def send_usdt(%SendUsdtRequested{} = event, sdk, opts \\ []) do
    case validate_send_request(event, opts) do
      :ok ->
        do_send_usdt(event, sdk)

      {:error, reason} ->
        {:error, reason,
         [
           %SendFailed{
             destination: event.address,
             amount: event.amount,
             reason: reason,
             timestamp: event.timestamp,
             version: 1
           }
         ]}
    end
  end

  defp validate_send_request(%SendUsdtRequested{} = req, opts) do
    with :ok <- validate_send_address(req.address) do
      validate_send_amount(req.amount, Keyword.get(opts, :max_usdt_send, @default_max_usdt_send))
    end
  end

  defp validate_send_address(nil), do: {:error, :missing_address}
  defp validate_send_address(""), do: {:error, :invalid_address}

  defp validate_send_address(address) when is_binary(address) do
    if valid_address?(address), do: :ok, else: {:error, :invalid_address}
  end

  defp validate_send_address(_), do: {:error, :invalid_address}

  defp validate_send_amount(nil, _max_usdt), do: {:error, :missing_amount}

  defp validate_send_amount(amount, max_usdt) do
    cond do
      not is_struct(amount, Decimal) ->
        {:error, :invalid_amount}

      Decimal.compare(amount, Decimal.new(0)) != :gt ->
        {:error, :invalid_amount}

      Decimal.compare(amount, max_usdt) == :gt ->
        {:error, :amount_too_large}

      true ->
        :ok
    end
  end

  defp do_send_usdt(event, sdk) do
    fee_rate = normalize_fee_rate(event.fee_rate)

    case sdk_send_usdt(sdk, event.address, event.amount, fee_rate) do
      {:ok, result} ->
        :telemetry.execute([:breez, :liquid, :usdt_sent], %{amount: event.amount}, %{})

        {:ok,
         [
           %UsdtSent{
             txid: result.txid,
             address: event.address,
             amount: event.amount,
             fee: result.fee,
             timestamp: event.timestamp,
             version: 1
           }
         ]}

      {:error, reason} ->
        {:error, reason,
         [
           %SendFailed{
             destination: event.address,
             amount: event.amount,
             reason: normalize_error(reason),
             timestamp: event.timestamp,
             version: 1
           }
         ]}
    end
  end

  defp normalize_fee_rate(rate) when rate in @supported_fee_rates, do: rate
  defp normalize_fee_rate(_), do: :normal

  # --- Validation Helpers ---

  @doc """
  Checks if an asset is supported.
  """
  @spec supported_asset?(atom()) :: boolean()
  def supported_asset?(asset), do: asset in @supported_assets

  @doc """
  Returns list of supported assets.
  """
  @spec supported_assets() :: [atom()]
  def supported_assets, do: @supported_assets

  @doc """
  Validates a Liquid address format.

  ## Note
  This is a basic format check. For production, use SDK validation.
  """
  @spec valid_address?(String.t()) :: boolean()
  def valid_address?(address) when is_binary(address) do
    byte_size(address) >= 20 and
      byte_size(address) <= 100 and
      String.match?(address, ~r/^[A-Za-z0-9]+$/)
  end

  def valid_address?(_), do: false

  # --- SDK Wrappers ---

  defp sdk_create_address(%{create_address: create_fn}, asset) do
    validate_sdk_address_result(create_fn.(asset))
  end

  defp sdk_create_address(sdk, asset) when is_atom(sdk) do
    if function_exported?(sdk, :create_address, 1) do
      validate_sdk_address_result(sdk.create_address(asset))
    else
      {:error, :sdk_not_configured}
    end
  end

  defp sdk_create_address(_sdk, _asset), do: {:error, :sdk_not_configured}

  defp validate_sdk_address_result({:ok, addr} = result) when is_binary(addr), do: result
  defp validate_sdk_address_result({:error, _} = err), do: err
  defp validate_sdk_address_result(_), do: {:error, :invalid_sdk_response}

  defp sdk_send_usdt(%{send_usdt: send_fn}, address, amount, fee_rate) do
    validate_sdk_send_result(send_fn.(address, amount, fee_rate))
  end

  defp sdk_send_usdt(sdk, address, amount, fee_rate) when is_atom(sdk) do
    if function_exported?(sdk, :send_usdt, 3) do
      validate_sdk_send_result(sdk.send_usdt(address, amount, fee_rate))
    else
      {:error, :sdk_not_configured}
    end
  end

  defp sdk_send_usdt(_sdk, _address, _amount, _fee_rate), do: {:error, :sdk_not_configured}

  defp validate_sdk_send_result({:ok, %{txid: t, fee: _f} = result}) when is_binary(t),
    do: {:ok, result}

  defp validate_sdk_send_result({:error, _} = err), do: err
  defp validate_sdk_send_result(_), do: {:error, :invalid_sdk_response}

  # --- Error Normalization ---

  defp normalize_error(:insufficient_funds), do: :insufficient_balance
  defp normalize_error(:bad_address), do: :invalid_address
  defp normalize_error(:network_error), do: :network_error
  defp normalize_error(:connection_timeout), do: :timeout
  defp normalize_error(other) when is_atom(other), do: other
  defp normalize_error(other) when is_binary(other), do: :sdk_error
  defp normalize_error(_other), do: :unknown_error
end
