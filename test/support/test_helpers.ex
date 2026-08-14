defmodule Breez.Test.Helpers do
  @moduledoc """
  Test helper functions for Breez tests.
  """

  @doc """
  Generates a random BOLT11-like invoice for testing.

  Note: These are not cryptographically valid BOLT11 invoices,
  but have the correct format for basic parsing tests. Amounts are
  encoded per the BOLT11 multiplier rules (nano units, 1n = 0.1 sat).
  """
  # Bech32 alphabet for encoding tagged fields
  @bech32_alphabet ~c"qpzry9x8gf2tvdw0s3jn54khce6mua7l"

  @spec generate_bolt11(keyword()) :: String.t()
  def generate_bolt11(opts \\ []) do
    network = Keyword.get(opts, :network, :mainnet)
    amount_sats = Keyword.get(opts, :amount_sats, 100_000)

    prefix =
      case network do
        :mainnet -> "lnbc"
        :testnet -> "lntb"
        :regtest -> "lnbcrt"
      end

    # Build a minimal but structurally valid BOLT11 data section:
    # 7 chars timestamp + tagged fields + 104 chars signature
    # Tag 'p' (value 1) = payment hash, data_length = 52 bech32 chars = 32 bytes
    timestamp_chars =
      int_to_bech32_chars(Keyword.get(opts, :timestamp, System.system_time(:second)), 7)

    payment_hash_bytes = :crypto.strong_rand_bytes(32)
    payment_hash_bech32 = bytes_to_bech32(payment_hash_bytes, 52)

    # Tag p = bech32 value 1 = char 'p'
    # Data length 52: high = div(52, 32) = 1 = 'p', low = rem(52, 32) = 20 = 'j'
    tag_chars = [?p, Enum.at(@bech32_alphabet, 1), Enum.at(@bech32_alphabet, 20)]

    # Signature placeholder (104 bech32 chars)
    sig_chars = List.duplicate(?q, 104)

    data_part =
      List.to_string(timestamp_chars ++ tag_chars ++ payment_hash_bech32 ++ sig_chars)

    "#{prefix}#{encode_amount(amount_sats)}1#{data_part}"
  end

  # Encodes a satoshi amount per BOLT11 multiplier rules, using nano
  # units (1n = 0.1 sat) so any whole-satoshi amount round-trips
  # exactly: N sats ⇔ (N × 10)n.
  defp encode_amount(nil), do: ""
  defp encode_amount(sats), do: "#{sats * 10}n"

  # Big-endian 5-bit groups, exactly `count` chars.
  defp int_to_bech32_chars(int, count) do
    for shift <- (count - 1)..0//-1 do
      Enum.at(@bech32_alphabet, int |> div(Integer.pow(2, shift * 5)) |> rem(32))
    end
  end

  defp bytes_to_bech32(bytes, char_count) do
    # Convert 8-bit bytes to 5-bit bech32 values
    bits = for <<b::5 <- bytes>>, do: b

    bits
    |> Enum.take(char_count)
    |> pad_to(char_count)
    |> Enum.map(&Enum.at(@bech32_alphabet, &1))
  end

  defp pad_to(list, count) when length(list) >= count, do: Enum.take(list, count)
  defp pad_to(list, count), do: list ++ List.duplicate(0, count - length(list))

  @doc """
  Generates a BOLT11 invoice with a raw amount string (e.g., "100u", "1m", "1000p").
  Useful for testing specific multiplier parsing.
  """
  @spec generate_bolt11_raw(keyword()) :: String.t()
  def generate_bolt11_raw(opts) do
    prefix = Keyword.get(opts, :prefix, "lnbc")
    amount = Keyword.get(opts, :amount, "")

    timestamp_chars = int_to_bech32_chars(System.system_time(:second), 7)

    payment_hash_bytes = :crypto.strong_rand_bytes(32)
    payment_hash_bech32 = bytes_to_bech32(payment_hash_bytes, 52)

    tag_chars = [?p, Enum.at(@bech32_alphabet, 1), Enum.at(@bech32_alphabet, 20)]

    sig_chars = List.duplicate(?q, 104)

    data_part =
      List.to_string(timestamp_chars ++ tag_chars ++ payment_hash_bech32 ++ sig_chars)

    "#{prefix}#{amount}1#{data_part}"
  end

  @doc """
  Generates a random payment hash.
  """
  @spec generate_payment_hash() :: String.t()
  def generate_payment_hash do
    :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)
  end

  @doc """
  Generates a random preimage.
  """
  @spec generate_preimage() :: String.t()
  def generate_preimage do
    :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)
  end

  @doc """
  Generates a random Liquid address.
  """
  @spec generate_liquid_address(atom()) :: String.t()
  def generate_liquid_address(asset \\ :usdt) do
    suffix = :crypto.strong_rand_bytes(16) |> Base.encode16(case: :lower)

    case asset do
      :lbtc -> "ex1q#{suffix}"
      :usdt -> "VJL#{suffix}"
      _ -> "VJL#{suffix}"
    end
  end

  @doc """
  Generates a random transaction ID.
  """
  @spec generate_txid() :: String.t()
  def generate_txid do
    :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)
  end

  @doc """
  Generates a random swap ID.
  """
  @spec generate_swap_id() :: String.t()
  def generate_swap_id do
    "swap_#{:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)}"
  end

  @doc """
  Generates a random quote ID.
  """
  @spec generate_quote_id() :: String.t()
  def generate_quote_id do
    "quote_#{:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)}"
  end

  @doc """
  Generates a random pubkey hash.
  """
  @spec generate_pubkey_hash() :: String.t()
  def generate_pubkey_hash do
    :crypto.strong_rand_bytes(20) |> Base.encode16(case: :lower)
  end

  @doc """
  Returns the payment hash (hex) corresponding to a preimage (hex) —
  sha256, the Lightning receipt property.
  """
  @spec preimage_payment_hash(String.t()) :: String.t()
  def preimage_payment_hash(preimage_hex) do
    {:ok, raw} = Base.decode16(preimage_hex, case: :lower)
    :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)
  end

  @doc """
  Creates a mock SDK that returns success for all operations.
  """
  @spec mock_sdk(keyword()) :: map()
  def mock_sdk(opts \\ []) do
    %{
      create_invoice:
        Keyword.get(opts, :create_invoice, fn amount, _desc, _expiry ->
          {:ok, %{bolt11: generate_bolt11(amount_sats: amount), payment_hash: generate_payment_hash()}}
        end),
      pay_invoice:
        Keyword.get(opts, :pay_invoice, fn _bolt11, max_fee ->
          preimage = generate_preimage()

          {:ok,
           %{
             payment_hash: preimage_payment_hash(preimage),
             preimage: preimage,
             amount_sats: 100_000,
             fee_sats: min(max_fee, 100)
           }}
        end),
      create_address:
        Keyword.get(opts, :create_address, fn asset ->
          {:ok, generate_liquid_address(asset)}
        end),
      send_usdt:
        Keyword.get(opts, :send_usdt, fn _addr, _amount, _fee_rate ->
          {:ok, %{txid: generate_txid(), fee: Decimal.new("0.10")}}
        end),
      get_swap_quote:
        Keyword.get(opts, :get_swap_quote, fn _from, _to, amount ->
          fee = div(amount, 100)

          {:ok,
           %{
             id: generate_quote_id(),
             receive_amount: amount - fee,
             fee_sats: fee,
             expires_at: DateTime.add(DateTime.utc_now(), 600, :second)
           }}
        end),
      execute_swap:
        Keyword.get(opts, :execute_swap, fn _quote_id ->
          {:ok, %{swap_id: generate_swap_id()}}
        end),
      check_swap_status:
        Keyword.get(opts, :check_swap_status, fn _swap_id ->
          {:ok,
           %{
             status: :completed,
             from_channel: :lightning,
             to_channel: :liquid,
             sent_amount: 100_000,
             received_amount: 99_000,
             fee_sats: 1000
           }}
        end)
    }
  end

  @doc """
  Creates a mock SDK that returns errors.
  """
  @spec error_sdk(atom()) :: map()
  def error_sdk(error_reason) do
    %{
      create_invoice: fn _a, _d, _e -> {:error, error_reason} end,
      pay_invoice: fn _b, _m -> {:error, error_reason} end,
      create_address: fn _a -> {:error, error_reason} end,
      send_usdt: fn _a, _am, _f -> {:error, error_reason} end,
      get_swap_quote: fn _f, _t, _a -> {:error, error_reason} end,
      execute_swap: fn _q -> {:error, error_reason} end,
      check_swap_status: fn _s -> {:error, error_reason} end
    }
  end
end
