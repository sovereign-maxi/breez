defmodule Breez.WebhooksTest do
  use ExUnit.Case, async: true

  alias Breez.Events.{
    DepositConfirmed,
    DepositReceived,
    SwapCompleted,
    SwapFailed,
    WithdrawalConfirmed
  }

  alias Breez.Test.Helpers
  alias Breez.Webhooks

  describe "handle_callback/2 - invoice_paid" do
    test "transforms invoice_paid callback to DepositConfirmed" do
      payment_hash = Helpers.generate_payment_hash()
      amount = Faker.random_between(1000, 1_000_000)
      timestamp = DateTime.utc_now()

      callback = %{
        type: :invoice_paid,
        payment_hash: payment_hash,
        amount_sats: amount
      }

      assert {:ok, [%DepositConfirmed{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.payment_hash == payment_hash
      assert event.amount_sats == amount
      assert event.channel == :lightning
      assert event.confirmations == 1
      assert event.timestamp == timestamp
      assert event.version == 1
    end

    test "includes fee_sats when provided" do
      callback = %{
        type: :invoice_paid,
        payment_hash: Helpers.generate_payment_hash(),
        amount_sats: 100_000,
        fee_sats: 100
      }

      assert {:ok, [event]} = Webhooks.handle_callback(callback, DateTime.utc_now())
      assert event.fee_sats == 100
    end
  end

  describe "handle_callback/2 - invoice_received" do
    test "transforms invoice_received callback to DepositReceived" do
      payment_hash = Helpers.generate_payment_hash()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :invoice_received,
        payment_hash: payment_hash,
        amount_sats: 50_000
      }

      assert {:ok, [%DepositReceived{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.payment_hash == payment_hash
      assert event.amount_sats == 50_000
      assert event.channel == :lightning
    end
  end

  describe "handle_callback/2 - payment_sent" do
    test "transforms payment_sent callback to WithdrawalConfirmed" do
      payment_hash = Helpers.generate_payment_hash()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :payment_sent,
        payment_hash: payment_hash,
        amount_sats: 75_000,
        fee_sats: 50
      }

      assert {:ok, [%WithdrawalConfirmed{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.payment_hash == payment_hash
      assert event.amount_sats == 75_000
      assert event.fee_sats == 50
      assert event.channel == :lightning
    end
  end

  describe "handle_callback/2 - liquid_tx_confirmed" do
    test "transforms incoming liquid tx to DepositConfirmed" do
      txid = Helpers.generate_txid()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :liquid_tx_confirmed,
        txid: txid,
        amount_sats: 100_000,
        incoming: true,
        confirmations: 2
      }

      assert {:ok, [%DepositConfirmed{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.payment_hash == txid
      assert event.amount_sats == 100_000
      assert event.channel == :liquid
      assert event.confirmations == 2
    end

    test "transforms outgoing liquid tx to WithdrawalConfirmed" do
      txid = Helpers.generate_txid()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :liquid_tx_confirmed,
        txid: txid,
        amount_sats: 80_000,
        incoming: false,
        fee_sats: 100
      }

      assert {:ok, [%WithdrawalConfirmed{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.payment_hash == txid
      assert event.amount_sats == 80_000
      assert event.channel == :liquid
      assert event.fee_sats == 100
    end
  end

  describe "handle_callback/2 - liquid_tx_received" do
    test "transforms liquid_tx_received to DepositReceived" do
      txid = Helpers.generate_txid()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :liquid_tx_received,
        txid: txid,
        amount_sats: 50_000
      }

      assert {:ok, [%DepositReceived{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.payment_hash == txid
      assert event.channel == :liquid
    end
  end

  describe "handle_callback/2 - onchain_tx_confirmed" do
    test "transforms incoming onchain tx to DepositConfirmed" do
      txid = Helpers.generate_txid()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :onchain_tx_confirmed,
        txid: txid,
        amount_sats: 200_000,
        incoming: true,
        confirmations: 6
      }

      assert {:ok, [%DepositConfirmed{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.channel == :onchain
      assert event.confirmations == 6
    end

    test "transforms outgoing onchain tx to WithdrawalConfirmed" do
      txid = Helpers.generate_txid()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :onchain_tx_confirmed,
        txid: txid,
        amount_sats: 150_000,
        incoming: false,
        fee_sats: 1000
      }

      assert {:ok, [%WithdrawalConfirmed{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.channel == :onchain
      assert event.fee_sats == 1000
    end
  end

  describe "handle_callback/2 - swap_completed" do
    test "transforms swap_completed callback to SwapCompleted" do
      swap_id = Helpers.generate_swap_id()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :swap_completed,
        swap_id: swap_id,
        from_channel: :lightning,
        to_channel: :liquid,
        sent_amount: 100_000,
        received_amount: 99_000,
        fee_sats: 1000
      }

      assert {:ok, [%SwapCompleted{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.swap_id == swap_id
      assert event.from_channel == :lightning
      assert event.to_channel == :liquid
      assert event.sent_amount == 100_000
      assert event.received_amount == 99_000
      assert event.fee_sats == 1000
    end
  end

  describe "handle_callback/2 - swap_failed" do
    test "transforms swap_failed callback to SwapFailed" do
      swap_id = Helpers.generate_swap_id()
      timestamp = DateTime.utc_now()

      callback = %{
        type: :swap_failed,
        swap_id: swap_id,
        reason: :timeout
      }

      assert {:ok, [%SwapFailed{} = event]} = Webhooks.handle_callback(callback, timestamp)
      assert event.swap_id == swap_id
      assert event.reason == :timeout
    end

    test "normalizes swap error reasons" do
      callback = %{
        type: :swap_failed,
        swap_id: "swap_123",
        reason: :no_liquidity
      }

      assert {:ok, [event]} = Webhooks.handle_callback(callback, DateTime.utc_now())
      assert event.reason == :insufficient_liquidity
    end
  end

  describe "handle_callback/2 - unknown" do
    test "returns empty list for unknown callback type" do
      callback = %{type: :unknown_type, data: "test"}

      assert {:ok, []} = Webhooks.handle_callback(callback, DateTime.utc_now())
    end

    test "handles callback without type" do
      callback = %{data: "test"}

      assert {:error, :missing_type} = Webhooks.handle_callback(callback, DateTime.utc_now())
    end

    test "rejects structurally incomplete confirmed-tx callbacks without crashing" do
      assert {:error, :missing_txid} =
               Webhooks.handle_callback(%{type: :liquid_tx_confirmed}, DateTime.utc_now())

      assert {:error, :missing_txid} =
               Webhooks.handle_callback(%{type: :onchain_tx_confirmed}, DateTime.utc_now())
    end

    test "rejects wrong-typed fields without crashing" do
      callback = %{type: :invoice_paid, payment_hash: 12_345, amount_sats: 1000}

      assert {:error, :invalid_payment_hash} =
               Webhooks.handle_callback(callback, DateTime.utc_now())
    end
  end

  describe "handle_callbacks/2" do
    test "processes multiple callbacks" do
      timestamp = DateTime.utc_now()

      callbacks = [
        %{type: :invoice_paid, payment_hash: "hash_1", amount_sats: 1000},
        %{type: :invoice_paid, payment_hash: "hash_2", amount_sats: 2000},
        %{type: :payment_sent, payment_hash: "hash_3", amount_sats: 3000, fee_sats: 10}
      ]

      assert {:ok, events} = Webhooks.handle_callbacks(callbacks, timestamp)
      assert length(events) == 3
      assert Enum.count(events, &match?(%DepositConfirmed{}, &1)) == 2
      assert Enum.count(events, &match?(%WithdrawalConfirmed{}, &1)) == 1
    end

    test "flattens events from all callbacks" do
      callbacks = [
        %{type: :invoice_paid, payment_hash: "h1", amount_sats: 1000},
        %{type: :unknown},
        %{type: :invoice_paid, payment_hash: "h2", amount_sats: 2000}
      ]

      assert {:ok, events} = Webhooks.handle_callbacks(callbacks, DateTime.utc_now())
      assert length(events) == 2
    end

    test "skips malformed callbacks without crashing the batch" do
      callbacks = [
        # Incomplete: no txid — would have crashed the pre-fix deserializer.
        %{type: :liquid_tx_confirmed},
        %{type: :invoice_paid, payment_hash: "h1", amount_sats: 1000}
      ]

      assert {:ok, [%DepositConfirmed{}]} =
               Webhooks.handle_callbacks(callbacks, DateTime.utc_now())
    end
  end

  describe "validate_callback/1" do
    test "validates invoice_paid callback" do
      assert :ok =
               Webhooks.validate_callback(%{
                 type: :invoice_paid,
                 payment_hash: "abc",
                 amount_sats: 1000
               })
    end

    test "returns error for missing payment_hash" do
      assert {:error, :missing_payment_hash} =
               Webhooks.validate_callback(%{type: :invoice_paid, amount_sats: 1000})
    end

    test "returns error for missing amount" do
      assert {:error, :missing_amount} =
               Webhooks.validate_callback(%{type: :invoice_paid, payment_hash: "abc"})
    end

    test "returns error for invalid amount type" do
      assert {:error, :invalid_amount} =
               Webhooks.validate_callback(%{
                 type: :invoice_paid,
                 payment_hash: "abc",
                 amount_sats: "1000"
               })
    end

    test "returns error for negative amount" do
      assert {:error, :negative_amount} =
               Webhooks.validate_callback(%{
                 type: :invoice_paid,
                 payment_hash: "abc",
                 amount_sats: -100
               })
    end

    test "validates payment_sent callback" do
      assert :ok =
               Webhooks.validate_callback(%{
                 type: :payment_sent,
                 payment_hash: "abc",
                 amount_sats: 1000,
                 fee_sats: 10
               })

      assert {:error, :missing_fee} =
               Webhooks.validate_callback(%{
                 type: :payment_sent,
                 payment_hash: "abc",
                 amount_sats: 1000
               })
    end

    test "validates swap_completed callback" do
      assert :ok =
               Webhooks.validate_callback(%{
                 type: :swap_completed,
                 swap_id: "swap_123",
                 from_channel: :lightning,
                 to_channel: :liquid
               })

      assert {:error, :missing_swap_id} =
               Webhooks.validate_callback(%{
                 type: :swap_completed,
                 from_channel: :lightning,
                 to_channel: :liquid
               })
    end

    test "returns error for missing type" do
      assert {:error, :missing_type} = Webhooks.validate_callback(%{data: "test"})
    end

    test "returns ok for unknown but typed callbacks" do
      assert :ok = Webhooks.validate_callback(%{type: :unknown_type})
    end
  end

  describe "supported_types/0" do
    test "returns list of supported callback types" do
      types = Webhooks.supported_types()

      assert :invoice_paid in types
      assert :invoice_received in types
      assert :payment_sent in types
      assert :liquid_tx_confirmed in types
      assert :swap_completed in types
      assert :swap_failed in types
    end
  end
end
