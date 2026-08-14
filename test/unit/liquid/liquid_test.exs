defmodule Breez.LiquidTest do
  use ExUnit.Case, async: true

  alias Breez.Events.{
    AddressCreated,
    AddressCreationFailed,
    AddressRequested,
    SendFailed,
    SendUsdtRequested,
    UsdtSent
  }

  alias Breez.Liquid
  alias Breez.Test.Helpers

  describe "create_address/2" do
    test "creates USDT address successfully" do
      event = %AddressRequested{
        asset: :usdt,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [%AddressCreated{} = address]} = Liquid.create_address(event, Helpers.mock_sdk())
      assert is_binary(address.address)
      assert address.asset == :usdt
      assert address.pubkey_hash == event.pubkey_hash
      assert %DateTime{} = address.expires_at
      assert address.version == 1
    end

    test "creates L-BTC address successfully" do
      event = %AddressRequested{
        asset: :lbtc,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [%AddressCreated{} = address]} = Liquid.create_address(event, Helpers.mock_sdk())
      assert address.asset == :lbtc
    end

    test "sets correct expiry (24 hours)" do
      event = %AddressRequested{
        asset: :usdt,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [address]} = Liquid.create_address(event, Helpers.mock_sdk())

      expected_expiry = DateTime.add(event.timestamp, 24 * 3600, :second)
      assert DateTime.compare(address.expires_at, expected_expiry) == :eq
    end

    test "returns error for nil asset" do
      event = %AddressRequested{
        asset: nil,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :missing_asset, [%AddressCreationFailed{} = failed]} =
               Liquid.create_address(event, Helpers.mock_sdk())

      assert failed.reason == :missing_asset
    end

    test "returns error for unsupported asset" do
      event = %AddressRequested{
        asset: :btc,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :unsupported_asset, [%AddressCreationFailed{} = failed]} =
               Liquid.create_address(event, Helpers.mock_sdk())

      assert failed.reason == :unsupported_asset
      assert failed.asset == :btc
    end

    test "returns error when SDK fails" do
      error_sdk = Helpers.error_sdk(:sdk_error)

      event = %AddressRequested{
        asset: :usdt,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :sdk_error, [%AddressCreationFailed{} = failed]} =
               Liquid.create_address(event, error_sdk)

      assert failed.reason == :sdk_error
    end

    test "works with custom SDK function" do
      custom_sdk = %{
        create_address: fn _asset -> {:ok, "custom_address_123"} end
      }

      event = %AddressRequested{
        asset: :usdt,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [address]} = Liquid.create_address(event, custom_sdk)
      assert address.address == "custom_address_123"
    end
  end

  describe "send_usdt/2" do
    test "sends USDT successfully" do
      address = Helpers.generate_liquid_address(:usdt)
      amount = Decimal.new("100.50")

      event = %SendUsdtRequested{
        address: address,
        amount: amount,
        fee_rate: :normal,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [%UsdtSent{} = sent]} = Liquid.send_usdt(event, Helpers.mock_sdk())
      assert is_binary(sent.txid)
      assert sent.address == address
      assert Decimal.equal?(sent.amount, amount)
      assert %Decimal{} = sent.fee
      assert sent.version == 1
    end

    test "caller-supplied max_usdt_send cap is enforced" do
      event = %SendUsdtRequested{
        address: Helpers.generate_liquid_address(:usdt),
        amount: Decimal.new("2000"),
        fee_rate: :normal,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert {:error, :amount_too_large, _} =
               Liquid.send_usdt(event, Helpers.mock_sdk(), max_usdt_send: Decimal.new("1000"))

      assert {:ok, [_sent]} =
               Liquid.send_usdt(event, Helpers.mock_sdk(), max_usdt_send: Decimal.new("5000"))
    end

    test "handles different fee rates" do
      address = Helpers.generate_liquid_address(:usdt)

      for fee_rate <- [:low, :normal, :high] do
        event = %SendUsdtRequested{
          address: address,
          amount: Decimal.new("50.00"),
          fee_rate: fee_rate,
          timestamp: DateTime.utc_now()
        }

        assert {:ok, [sent]} = Liquid.send_usdt(event, Helpers.mock_sdk())
        assert %Decimal{} = sent.fee
      end
    end

    test "uses normal fee rate as default" do
      address = Helpers.generate_liquid_address(:usdt)

      event = %SendUsdtRequested{
        address: address,
        amount: Decimal.new("50.00"),
        fee_rate: nil,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [_sent]} = Liquid.send_usdt(event, Helpers.mock_sdk())
    end

    test "returns error for nil address" do
      event = %SendUsdtRequested{
        address: nil,
        amount: Decimal.new("100.00"),
        fee_rate: :normal,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :missing_address, [%SendFailed{} = failed]} =
               Liquid.send_usdt(event, Helpers.mock_sdk())

      assert failed.reason == :missing_address
    end

    test "returns error for empty address" do
      event = %SendUsdtRequested{
        address: "",
        amount: Decimal.new("100.00"),
        fee_rate: :normal,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :invalid_address, [%SendFailed{}]} =
               Liquid.send_usdt(event, Helpers.mock_sdk())
    end

    test "returns error for nil amount" do
      event = %SendUsdtRequested{
        address: Helpers.generate_liquid_address(:usdt),
        amount: nil,
        fee_rate: :normal,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :missing_amount, [%SendFailed{}]} =
               Liquid.send_usdt(event, Helpers.mock_sdk())
    end

    test "returns error for zero amount" do
      event = %SendUsdtRequested{
        address: Helpers.generate_liquid_address(:usdt),
        amount: Decimal.new("0"),
        fee_rate: :normal,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :invalid_amount, [%SendFailed{}]} =
               Liquid.send_usdt(event, Helpers.mock_sdk())
    end

    test "returns error for negative amount" do
      event = %SendUsdtRequested{
        address: Helpers.generate_liquid_address(:usdt),
        amount: Decimal.new("-100.00"),
        fee_rate: :normal,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :invalid_amount, [%SendFailed{}]} =
               Liquid.send_usdt(event, Helpers.mock_sdk())
    end

    test "returns error when SDK fails with insufficient balance" do
      error_sdk = Helpers.error_sdk(:insufficient_funds)

      event = %SendUsdtRequested{
        address: Helpers.generate_liquid_address(:usdt),
        amount: Decimal.new("1000000.00"),
        fee_rate: :normal,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :insufficient_funds, [%SendFailed{} = failed]} =
               Liquid.send_usdt(event, error_sdk)

      assert failed.reason == :insufficient_balance
    end

    test "includes destination and amount in failure event" do
      error_sdk = Helpers.error_sdk(:network_error)
      address = Helpers.generate_liquid_address(:usdt)
      amount = Decimal.new("100.00")

      event = %SendUsdtRequested{
        address: address,
        amount: amount,
        fee_rate: :normal,
        timestamp: DateTime.utc_now()
      }

      assert {:error, _, [%SendFailed{} = failed]} =
               Liquid.send_usdt(event, error_sdk)

      assert failed.destination == address
      assert Decimal.equal?(failed.amount, amount)
    end
  end

  describe "supported_asset?/1" do
    test "returns true for supported assets" do
      assert Liquid.supported_asset?(:usdt)
      assert Liquid.supported_asset?(:lbtc)
    end

    test "returns false for unsupported assets" do
      refute Liquid.supported_asset?(:btc)
      refute Liquid.supported_asset?(:eth)
      refute Liquid.supported_asset?(nil)
    end
  end

  describe "supported_assets/0" do
    test "returns list of supported assets" do
      assets = Liquid.supported_assets()

      assert :usdt in assets
      assert :lbtc in assets
      assert length(assets) == 2
    end
  end

  describe "valid_address?/1" do
    test "returns true for valid-looking addresses" do
      assert Liquid.valid_address?("VJL" <> String.duplicate("a", 30))
      assert Liquid.valid_address?("ex1q" <> String.duplicate("a", 30))
    end

    test "returns false for too short addresses" do
      refute Liquid.valid_address?("VJL123")
    end

    test "returns false for too long addresses" do
      refute Liquid.valid_address?(String.duplicate("a", 101))
    end

    test "returns false for addresses with invalid characters" do
      refute Liquid.valid_address?("VJL!@#$%^&*()")
    end

    test "returns false for non-string input" do
      refute Liquid.valid_address?(nil)
      refute Liquid.valid_address?(123)
    end
  end

  describe "SDK configuration" do
    test "returns error when SDK not configured" do
      event = %AddressRequested{
        asset: :usdt,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :sdk_not_configured, _} = Liquid.create_address(event, :unconfigured)
    end
  end
end
