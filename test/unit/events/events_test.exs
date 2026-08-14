defmodule Breez.EventsTest do
  use ExUnit.Case, async: true

  alias Breez.Events.{
    AddressCreated,
    AddressCreationFailed,
    AddressRequested,
    DepositConfirmed,
    DepositReceived,
    InvoiceCreated,
    InvoiceCreationFailed,
    InvoiceRequested,
    PaymentFailed,
    PaymentRequested,
    PaymentSent,
    RefundFailed,
    RefundProcessed,
    RefundRequested,
    SendFailed,
    SendUsdtRequested,
    SwapCompleted,
    SwapFailed,
    SwapInitiated,
    SwapQuoteReceived,
    SwapRequested,
    UsdtSent,
    WithdrawalConfirmed
  }

  alias Breez.Test.Helpers

  describe "Lightning events" do
    test "InvoiceRequested has correct structure" do
      event = %InvoiceRequested{
        amount_sats: 100_000,
        description: "Test payment",
        expiry_seconds: 3600,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        reference: "order_123",
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.amount_sats == 100_000
    end

    test "InvoiceCreated has correct structure" do
      event = %InvoiceCreated{
        bolt11: Helpers.generate_bolt11(),
        payment_hash: Helpers.generate_payment_hash(),
        amount_sats: 100_000,
        expires_at: DateTime.utc_now(),
        pubkey_hash: Helpers.generate_pubkey_hash(),
        reference: "order_123",
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert is_binary(event.bolt11)
    end

    test "InvoiceCreationFailed has correct structure" do
      event = %InvoiceCreationFailed{
        amount_sats: 100_000,
        reason: :channel_not_ready,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.reason == :channel_not_ready
    end

    test "PaymentRequested has correct structure" do
      event = %PaymentRequested{
        bolt11: Helpers.generate_bolt11(),
        max_fee_sats: 1000,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
    end

    test "PaymentSent has correct structure" do
      event = %PaymentSent{
        payment_hash: Helpers.generate_payment_hash(),
        preimage: Helpers.generate_preimage(),
        amount_sats: 50_000,
        fee_sats: 100,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert is_binary(event.preimage)
    end

    test "PaymentFailed has correct structure" do
      event = %PaymentFailed{
        payment_hash: Helpers.generate_payment_hash(),
        reason: :no_route,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.reason == :no_route
    end
  end

  describe "Liquid events" do
    test "AddressRequested has correct structure" do
      event = %AddressRequested{
        asset: :usdt,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.asset == :usdt
    end

    test "AddressCreated has correct structure" do
      event = %AddressCreated{
        address: Helpers.generate_liquid_address(:usdt),
        asset: :usdt,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        expires_at: DateTime.utc_now(),
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert is_binary(event.address)
    end

    test "AddressCreationFailed has correct structure" do
      event = %AddressCreationFailed{
        asset: :btc,
        reason: :unsupported_asset,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
    end

    test "SendUsdtRequested has correct structure" do
      event = %SendUsdtRequested{
        address: Helpers.generate_liquid_address(:usdt),
        amount: Decimal.new("100.50"),
        fee_rate: :normal,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert %Decimal{} = event.amount
    end

    test "UsdtSent has correct structure" do
      event = %UsdtSent{
        txid: Helpers.generate_txid(),
        address: Helpers.generate_liquid_address(:usdt),
        amount: Decimal.new("100.50"),
        fee: Decimal.new("0.10"),
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert is_binary(event.txid)
    end

    test "SendFailed has correct structure" do
      event = %SendFailed{
        destination: Helpers.generate_liquid_address(:usdt),
        amount: Decimal.new("100.00"),
        reason: :insufficient_balance,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
    end
  end

  describe "Refund events" do
    test "RefundRequested has correct structure" do
      event = %RefundRequested{
        payment_hash: Helpers.generate_payment_hash(),
        pubkey_hash: Helpers.generate_pubkey_hash(),
        reason: :payment_failed,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
    end

    test "RefundProcessed has correct structure" do
      event = %RefundProcessed{
        payment_hash: Helpers.generate_payment_hash(),
        pubkey_hash: Helpers.generate_pubkey_hash(),
        amount_sats: 50_000,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
    end

    test "RefundFailed has correct structure" do
      event = %RefundFailed{
        payment_hash: Helpers.generate_payment_hash(),
        reason: :not_found,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
    end
  end

  describe "Webhook events" do
    test "DepositReceived has correct structure" do
      event = %DepositReceived{
        payment_hash: Helpers.generate_payment_hash(),
        amount_sats: 100_000,
        channel: :lightning,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.channel == :lightning
    end

    test "DepositConfirmed has correct structure" do
      event = %DepositConfirmed{
        payment_hash: Helpers.generate_payment_hash(),
        amount_sats: 100_000,
        channel: :liquid,
        confirmations: 2,
        fee_sats: 100,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.confirmations == 2
    end

    test "WithdrawalConfirmed has correct structure" do
      event = %WithdrawalConfirmed{
        payment_hash: Helpers.generate_payment_hash(),
        amount_sats: 75_000,
        fee_sats: 500,
        channel: :onchain,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.fee_sats == 500
    end
  end

  describe "Swap events" do
    test "SwapRequested has correct structure" do
      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: 100_000,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.from_channel == :lightning
      assert event.to_channel == :liquid
    end

    test "SwapQuoteReceived has correct structure" do
      event = %SwapQuoteReceived{
        from_channel: :lightning,
        to_channel: :liquid,
        send_amount: 100_000,
        receive_amount: 99_000,
        fee_sats: 1000,
        expires_at: DateTime.utc_now(),
        quote_id: Helpers.generate_quote_id(),
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.fee_sats == 1000
    end

    test "SwapInitiated has correct structure" do
      event = %SwapInitiated{
        swap_id: Helpers.generate_swap_id(),
        from_channel: :lightning,
        to_channel: :liquid,
        send_amount: 100_000,
        fee_sats: 1000,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert is_binary(event.swap_id)
    end

    test "SwapCompleted has correct structure" do
      event = %SwapCompleted{
        swap_id: Helpers.generate_swap_id(),
        from_channel: :lightning,
        to_channel: :liquid,
        sent_amount: 100_000,
        received_amount: 99_000,
        fee_sats: 1000,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.sent_amount - event.received_amount == event.fee_sats
    end

    test "SwapFailed has correct structure" do
      event = %SwapFailed{
        swap_id: Helpers.generate_swap_id(),
        reason: :insufficient_liquidity,
        timestamp: DateTime.utc_now()
      }

      assert event.version == 1
      assert event.reason == :insufficient_liquidity
    end
  end

  describe "event serialization compatibility" do
    test "events can be encoded to JSON" do
      events = [
        %InvoiceRequested{amount_sats: 1000, timestamp: DateTime.utc_now()},
        %InvoiceCreated{
          bolt11: "lnbc...",
          payment_hash: "abc",
          amount_sats: 1000,
          expires_at: DateTime.utc_now(),
          timestamp: DateTime.utc_now()
        },
        %PaymentSent{
          payment_hash: "abc",
          preimage: "def",
          amount_sats: 1000,
          fee_sats: 10,
          timestamp: DateTime.utc_now()
        }
      ]

      for event <- events do
        # Events should be serializable via Core.Events.Serializer
        map = Map.from_struct(event)
        assert {:ok, _json} = Jason.encode(map)
      end
    end
  end
end
