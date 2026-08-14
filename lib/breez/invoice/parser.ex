defmodule Breez.Invoice.Parser do
  @moduledoc """
  BOLT11 invoice parsing and validation.

  ## BOLT11 Structure

  A BOLT11 invoice has the format: `ln` + network + amount + separator + data + checksum

  Examples:
  - `lnbc` - Bitcoin mainnet
  - `lntb` - Bitcoin testnet
  - `lnbcrt` - Bitcoin regtest

  The amount is encoded before the separator `1`:
  - `lnbc100n` - 10 satoshis (n = nano-bitcoin: 100 × 10⁻⁹ BTC)
  - `lnbc1m` - 100,000 satoshis (m = milli-bitcoin)
  - `lnbc1` - No amount specified (0 or user-defined)

  ## Implementation Note

  For production, use a proper BOLT11 library like `ex_bolt11` or parse via
  the Breez SDK's built-in decoder. This module provides the interface and
  basic validation.

  ## Limitations

  - Bech32 checksum is **not** validated. Use `format_valid?/1` for format-only checks.
  - For cryptographic verification, use the SDK's built-in decoder.

  ## Examples

      iex> Breez.Invoice.Parser.parse("lnbc100n1pj...")
      {:ok, %{payment_hash: "...", amount_sats: 10, network: :mainnet}}

      iex> Breez.Invoice.Parser.network("lnbc100n1pj...")
      :mainnet
  """

  @max_invoice_length 1500

  # Bech32 alphabet for BOLT11 data decoding
  @bech32_alphabet ~c"qpzry9x8gf2tvdw0s3jn54khce6mua7l"

  # BOLT11 default when no 'x' expiry tag is present
  @default_expiry_seconds 3600

  @type parsed_invoice :: %{
          payment_hash: String.t(),
          amount_sats: non_neg_integer() | nil,
          description: String.t() | nil,
          expires_at: DateTime.t(),
          network: atom()
        }

  # --- Parsing ---

  @doc """
  Parses a BOLT11 invoice string.

  ## Returns
  - `{:ok, parsed}` with amount_sats, payment_hash, description, expiry
  - `{:error, reason}` with reason atom

  ## Examples

      iex> {:ok, parsed} = Breez.Invoice.Parser.parse(valid_bolt11)
      iex> parsed.network
      :mainnet
  """
  @spec parse(String.t()) :: {:ok, parsed_invoice()} | {:error, atom()}
  def parse(bolt11) when is_binary(bolt11) do
    bolt11 = String.trim(bolt11) |> String.downcase()

    cond do
      bolt11 == "" ->
        {:error, :empty_invoice}

      String.length(bolt11) > @max_invoice_length ->
        {:error, :invoice_too_long}

      not valid_prefix?(bolt11) ->
        {:error, :invalid_prefix}

      String.length(bolt11) < 50 ->
        {:error, :invoice_too_short}

      not String.contains?(bolt11, "1") ->
        {:error, :missing_separator}

      true ->
        do_parse(bolt11)
    end
  end

  def parse(nil), do: {:error, :nil_invoice}
  def parse(_), do: {:error, :invalid_type}

  @doc """
  Parses a BOLT11 invoice, raising on error.
  """
  @spec parse!(String.t()) :: parsed_invoice()
  def parse!(bolt11) do
    case parse(bolt11) do
      {:ok, parsed} -> parsed
      {:error, reason} -> raise ArgumentError, "Invalid BOLT11 invoice: #{inspect(reason)}"
    end
  end

  # --- Validation ---

  @doc """
  Validates a BOLT11 invoice string.

  ## Returns
  - `:ok` if valid
  - `{:error, reason}` if invalid
  """
  @spec validate(String.t()) :: :ok | {:error, atom()}
  def validate(bolt11) do
    case parse(bolt11) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  @doc """
  Checks if a BOLT11 invoice has valid format.

  Note: This does **not** validate the bech32 checksum. It only checks
  structural validity (prefix, length, tagged fields).
  """
  @spec format_valid?(String.t()) :: boolean()
  def format_valid?(bolt11) do
    match?({:ok, _}, parse(bolt11))
  end

  @doc """
  Alias for `format_valid?/1`.

  Note: Bech32 checksum is not validated. See `format_valid?/1`.
  """
  @spec valid?(String.t()) :: boolean()
  def valid?(bolt11), do: format_valid?(bolt11)

  @doc """
  Checks if an invoice has expired.
  """
  @spec expired?(parsed_invoice()) :: boolean()
  def expired?(%{expires_at: expires_at}) do
    DateTime.compare(DateTime.utc_now(), expires_at) == :gt
  end

  def expired?(bolt11) when is_binary(bolt11) do
    case parse(bolt11) do
      {:ok, parsed} -> expired?(parsed)
      {:error, _} -> true
    end
  end

  # --- Field Extraction ---

  @doc """
  Extracts the payment hash from a BOLT11 invoice.
  """
  @spec payment_hash(String.t()) :: {:ok, String.t()} | {:error, atom()}
  def payment_hash(bolt11) do
    case parse(bolt11) do
      {:ok, %{payment_hash: hash}} -> {:ok, hash}
      error -> error
    end
  end

  @doc """
  Extracts the amount in satoshis from a BOLT11 invoice.

  Returns nil if the invoice has no amount specified.
  """
  @spec amount_sats(String.t()) :: {:ok, non_neg_integer() | nil} | {:error, atom()}
  def amount_sats(bolt11) do
    case parse(bolt11) do
      {:ok, %{amount_sats: amount}} -> {:ok, amount}
      error -> error
    end
  end

  @doc """
  Gets the network from a BOLT11 invoice.

  ## Returns
  - `:mainnet` - Bitcoin mainnet
  - `:testnet` - Bitcoin testnet
  - `:regtest` - Bitcoin regtest
  - `:unknown` - Unknown network
  """
  @spec network(String.t()) :: :mainnet | :testnet | :regtest | :unknown
  def network(bolt11) when is_binary(bolt11) do
    bolt11 = String.downcase(bolt11)

    cond do
      String.starts_with?(bolt11, "lnbcrt") -> :regtest
      String.starts_with?(bolt11, "lnbc") -> :mainnet
      String.starts_with?(bolt11, "lntb") -> :testnet
      true -> :unknown
    end
  end

  def network(_), do: :unknown

  # --- Private Helpers ---

  defp valid_prefix?(bolt11) do
    String.starts_with?(bolt11, "lnbc") or
      String.starts_with?(bolt11, "lntb") or
      String.starts_with?(bolt11, "lnbcrt")
  end

  defp do_parse(bolt11) do
    with {:ok, chars} <- data_chars(bolt11),
         {:ok, timestamp} <- decode_timestamp(chars),
         {:ok, fields} <- parse_tagged_fields(chars),
         {:ok, payment_hash} <- fetch_payment_hash(fields) do
      created_at = DateTime.from_unix!(timestamp)
      expiry = Map.get(fields, :expiry_seconds, @default_expiry_seconds)

      {:ok,
       %{
         payment_hash: payment_hash,
         amount_sats: parse_amount(bolt11),
         description: nil,
         expires_at: DateTime.add(created_at, expiry, :second),
         network: network(bolt11)
       }}
    end
  end

  defp parse_amount(bolt11) do
    case Regex.run(~r/^ln(?:bcrt|bc|tb)(\d+)([munp]?)1/, bolt11) do
      [_, amount_str, multiplier] ->
        amount = String.to_integer(amount_str)
        multiply_amount(amount, multiplier)

      _ ->
        nil
    end
  end

  defp multiply_amount(amount, "m"), do: amount * 100_000
  defp multiply_amount(amount, "u"), do: amount * 100
  # Sub-satoshi units round to the nearest satoshi: n = 0.1 sat, p = 0.0001 sat.
  defp multiply_amount(amount, "n"), do: div(amount + 5, 10)
  defp multiply_amount(amount, "p"), do: div(amount + 5_000, 10_000)
  defp multiply_amount(amount, ""), do: amount * 100_000_000

  # Splits off the bech32 data section: everything after the LAST "1".
  # The bech32 alphabet excludes "1", so the final "1" is always the
  # separator even when the amount digits contain "1".
  defp data_chars(bolt11) do
    case :binary.matches(bolt11, "1") do
      [] ->
        {:error, :missing_separator}

      matches ->
        {pos, _len} = List.last(matches)
        data_part = binary_part(bolt11, pos + 1, byte_size(bolt11) - pos - 1)

        # First 7 chars are the timestamp, last 104 are the signature.
        chars = String.to_charlist(data_part)

        if length(chars) > 7 + 104 do
          {:ok, chars}
        else
          {:error, :data_section_too_short}
        end
    end
  end

  # The timestamp is 35 bits, big-endian, in the first 7 data chars.
  defp decode_timestamp(chars) do
    chars
    |> Enum.take(7)
    |> bech32_chars_to_int()
  end

  defp parse_tagged_fields(chars) do
    tagged = Enum.slice(chars, 7, length(chars) - 7 - 104)
    walk_tagged(tagged, %{})
  end

  defp walk_tagged([], acc), do: {:ok, acc}
  defp walk_tagged(chars, _acc) when length(chars) < 3, do: {:error, :invalid_tagged_field}

  defp walk_tagged([tag_char, d1_char, d2_char | field_rest], acc) do
    with {:ok, tag} <- bech32_value(tag_char),
         {:ok, d1} <- bech32_value(d1_char),
         {:ok, d2} <- bech32_value(d2_char) do
      data_length = d1 * 32 + d2

      if length(field_rest) < data_length do
        {:error, :invalid_tagged_field}
      else
        {field_data, remaining} = Enum.split(field_rest, data_length)

        case collect_tag(tag, field_data, acc) do
          {:ok, acc} -> walk_tagged(remaining, acc)
          :error -> {:error, :invalid_tagged_field}
        end
      end
    else
      :error -> {:error, :invalid_character}
    end
  end

  # Tag 1 ('p'): payment hash — 52 bech32 chars holding 32 bytes.
  defp collect_tag(1, field_data, acc) do
    case bech32_to_bytes(field_data, 32) do
      {:ok, bytes} -> {:ok, Map.put(acc, :payment_hash, Base.encode16(bytes, case: :lower))}
      :error -> :error
    end
  end

  # Tag 6 ('x'): expiry in seconds, base-32 big-endian integer.
  defp collect_tag(6, field_data, acc) do
    case bech32_chars_to_int(field_data) do
      {:ok, seconds} -> {:ok, Map.put(acc, :expiry_seconds, seconds)}
      :error -> :error
    end
  end

  defp collect_tag(_tag, _field_data, acc), do: {:ok, acc}

  defp fetch_payment_hash(%{payment_hash: hash}) when is_binary(hash), do: {:ok, hash}
  defp fetch_payment_hash(_fields), do: {:error, :payment_hash_not_extractable}

  # Any character outside the bech32 alphabet fails the decode — a
  # corrupted invoice must never silently decode to a wrong hash.
  defp bech32_value(char) do
    case Enum.find_index(@bech32_alphabet, &(&1 == char)) do
      nil -> :error
      idx -> {:ok, idx}
    end
  end

  defp bech32_chars_to_int(chars) do
    Enum.reduce_while(chars, {:ok, 0}, fn char, {:ok, acc} ->
      case bech32_value(char) do
        {:ok, value} -> {:cont, {:ok, acc * 32 + value}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp bech32_to_bytes(chars, byte_count) do
    values =
      Enum.reduce_while(chars, [], fn char, acc ->
        case bech32_value(char) do
          {:ok, value} -> {:cont, [value | acc]}
          :error -> {:halt, :error}
        end
      end)

    case values do
      :error ->
        :error

      values ->
        bits =
          values
          |> Enum.reverse()
          |> Enum.reduce(<<>>, fn val, acc -> <<acc::bitstring, val::5>> end)

        if bit_size(bits) >= byte_count * 8 do
          <<bytes::binary-size(byte_count), _rest::bitstring>> = bits
          {:ok, bytes}
        else
          :error
        end
    end
  end
end
