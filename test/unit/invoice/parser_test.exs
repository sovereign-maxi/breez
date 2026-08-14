defmodule Breez.Invoice.ParserTest do
  use ExUnit.Case, async: true

  alias Breez.Invoice.Parser
  alias Breez.Test.Helpers

  describe "parse/1" do
    test "parses valid mainnet invoice" do
      bolt11 = Helpers.generate_bolt11(network: :mainnet, amount_sats: 100_000)

      assert {:ok, parsed} = Parser.parse(bolt11)
      assert parsed.network == :mainnet
      assert parsed.amount_sats == 100_000
      assert is_binary(parsed.payment_hash)
      assert %DateTime{} = parsed.expires_at
    end

    test "parses valid testnet invoice" do
      bolt11 = Helpers.generate_bolt11(network: :testnet, amount_sats: 50_000)

      assert {:ok, parsed} = Parser.parse(bolt11)
      assert parsed.network == :testnet
      assert parsed.amount_sats == 50_000
    end

    test "parses valid regtest invoice" do
      bolt11 = Helpers.generate_bolt11(network: :regtest, amount_sats: 1000)

      assert {:ok, parsed} = Parser.parse(bolt11)
      assert parsed.network == :regtest
    end

    test "handles invoice without amount" do
      # Invoice without amount in prefix -- use helper to generate valid tagged data
      bolt11 = Helpers.generate_bolt11(amount_sats: nil)

      assert {:ok, parsed} = Parser.parse(bolt11)
      assert parsed.amount_sats == nil
    end

    test "returns error for empty invoice" do
      assert {:error, :empty_invoice} = Parser.parse("")
      assert {:error, :empty_invoice} = Parser.parse("   ")
    end

    test "returns error for nil invoice" do
      assert {:error, :nil_invoice} = Parser.parse(nil)
    end

    test "returns error for invalid type" do
      assert {:error, :invalid_type} = Parser.parse(123)
      assert {:error, :invalid_type} = Parser.parse(%{})
    end

    test "returns error for invalid prefix" do
      assert {:error, :invalid_prefix} = Parser.parse("invalid123")
      assert {:error, :invalid_prefix} = Parser.parse("btc1qtest")
    end

    test "returns error for too short invoice" do
      assert {:error, :invoice_too_short} = Parser.parse("lnbc1")
    end

    test "returns error for too long invoice" do
      long_invoice = "lnbc1" <> String.duplicate("a", 1500)
      assert {:error, :invoice_too_long} = Parser.parse(long_invoice)
    end

    test "returns error for missing separator" do
      # No "1" separator
      assert {:error, :missing_separator} = Parser.parse("lnbc" <> String.duplicate("a", 50))
    end

    test "handles uppercase input" do
      bolt11 = Helpers.generate_bolt11() |> String.upcase()
      assert {:ok, parsed} = Parser.parse(bolt11)
      assert parsed.network == :mainnet
    end

    test "trims whitespace" do
      bolt11 = "  " <> Helpers.generate_bolt11() <> "  \n"
      assert {:ok, _} = Parser.parse(bolt11)
    end
  end

  describe "parse!/1" do
    test "returns parsed invoice on success" do
      bolt11 = Helpers.generate_bolt11()
      parsed = Parser.parse!(bolt11)

      assert parsed.network == :mainnet
      assert is_binary(parsed.payment_hash)
    end

    test "raises on invalid invoice" do
      assert_raise ArgumentError, ~r/Invalid BOLT11/, fn ->
        Parser.parse!("invalid")
      end
    end
  end

  describe "validate/1" do
    test "returns :ok for valid invoice" do
      bolt11 = Helpers.generate_bolt11()
      assert :ok = Parser.validate(bolt11)
    end

    test "returns error for invalid invoice" do
      assert {:error, :invalid_prefix} = Parser.validate("invalid")
    end
  end

  describe "valid?/1" do
    test "returns true for valid invoice" do
      bolt11 = Helpers.generate_bolt11()
      assert Parser.valid?(bolt11)
    end

    test "returns false for invalid invoice" do
      refute Parser.valid?("invalid")
      refute Parser.valid?(nil)
    end
  end

  describe "expired?/1" do
    test "returns false for non-expired invoice" do
      parsed = %{expires_at: DateTime.add(DateTime.utc_now(), 3600, :second)}
      refute Parser.expired?(parsed)
    end

    test "returns true for expired invoice" do
      parsed = %{expires_at: DateTime.add(DateTime.utc_now(), -3600, :second)}
      assert Parser.expired?(parsed)
    end

    test "handles bolt11 string input" do
      bolt11 = Helpers.generate_bolt11()
      # Fresh invoice should not be expired
      refute Parser.expired?(bolt11)
    end

    test "returns true for invalid bolt11" do
      assert Parser.expired?("invalid")
    end
  end

  describe "payment_hash/1" do
    test "extracts payment hash from valid invoice" do
      bolt11 = Helpers.generate_bolt11()

      assert {:ok, hash} = Parser.payment_hash(bolt11)
      assert is_binary(hash)
      assert String.length(hash) == 64
    end

    test "returns error for invalid invoice" do
      assert {:error, :invalid_prefix} = Parser.payment_hash("invalid")
    end
  end

  describe "amount_sats/1" do
    test "extracts amount from valid invoice" do
      bolt11 = Helpers.generate_bolt11(amount_sats: 50_000)

      assert {:ok, amount} = Parser.amount_sats(bolt11)
      assert amount == 50_000
    end

    test "returns nil for invoice without amount" do
      bolt11 = Helpers.generate_bolt11(amount_sats: nil)

      assert {:ok, nil} = Parser.amount_sats(bolt11)
    end
  end

  describe "network/1" do
    test "returns :mainnet for lnbc prefix" do
      assert :mainnet = Parser.network("lnbc100n1...")
    end

    test "returns :testnet for lntb prefix" do
      assert :testnet = Parser.network("lntb100n1...")
    end

    test "returns :regtest for lnbcrt prefix" do
      assert :regtest = Parser.network("lnbcrt100n1...")
    end

    test "returns :unknown for invalid prefix" do
      assert :unknown = Parser.network("invalid")
      assert :unknown = Parser.network(nil)
    end
  end

  describe "amount parsing multipliers" do
    test "parses nano-bitcoin per BOLT11 (0.1 sat per unit)" do
      bolt11 = Helpers.generate_bolt11_raw(prefix: "lnbc", amount: "100n")

      {:ok, parsed} = Parser.parse(bolt11)
      assert parsed.amount_sats == 10
    end

    test "parses micro-bitcoin" do
      bolt11 = Helpers.generate_bolt11_raw(prefix: "lnbc", amount: "100u")

      {:ok, parsed} = Parser.parse(bolt11)
      assert parsed.amount_sats == 10_000
    end

    test "parses milli-bitcoin" do
      bolt11 = Helpers.generate_bolt11_raw(prefix: "lnbc", amount: "1m")

      {:ok, parsed} = Parser.parse(bolt11)
      assert parsed.amount_sats == 100_000
    end

    test "parses pico-bitcoin (0.0001 sat per unit, sub-sat rounds to nearest)" do
      bolt11 = Helpers.generate_bolt11_raw(prefix: "lnbc", amount: "1000p")

      {:ok, parsed} = Parser.parse(bolt11)
      # 1000 pico-BTC = 0.1 sats — rounds to zero; sub-satoshi
      # amounts are unpayable on Lightning regardless.
      assert parsed.amount_sats == 0
    end

    test "helper-generated invoices round-trip their satoshi amount" do
      for sats <- [100, 36_848, 100_000] do
        bolt11 = Helpers.generate_bolt11(amount_sats: sats)

        {:ok, parsed} = Parser.parse(bolt11)
        assert parsed.amount_sats == sats
      end
    end

    test "expiry derives from the invoice timestamp, not parse time" do
      bolt11 = Helpers.generate_bolt11(amount_sats: 1000)

      {:ok, parsed} = Parser.parse(bolt11)

      # The helper stamps the current time with no expiry tag, so the
      # BOLT11 default (3600s) applies from the embedded timestamp.
      delta = DateTime.diff(parsed.expires_at, DateTime.utc_now(), :second)
      assert delta > 3_500 and delta <= 3_600
    end
  end
end
