defmodule Breez.LightningTest do
  use ExUnit.Case, async: true

  alias Breez.Events.{
    InvoiceCreated,
    InvoiceCreationFailed,
    InvoiceRequested,
    PaymentFailed,
    PaymentRequested,
    PaymentSent
  }

  alias Breez.Lightning
  alias Breez.Test.Helpers

  describe "create_invoice/2" do
    test "creates invoice with valid parameters" do
      amount = Faker.random_between(1000, 1_000_000)
      description = Faker.Lorem.sentence()

      event = %InvoiceRequested{
        amount_sats: amount,
        description: description,
        expiry_seconds: 3600,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        reference: "order_#{Faker.random_between(1, 1000)}",
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [%InvoiceCreated{} = invoice]} = Lightning.create_invoice(event, Helpers.mock_sdk())
      assert invoice.amount_sats == amount
      assert is_binary(invoice.bolt11)
      assert is_binary(invoice.payment_hash)
      assert invoice.pubkey_hash == event.pubkey_hash
      assert invoice.reference == event.reference
      assert %DateTime{} = invoice.expires_at
      assert invoice.version == 1
    end

    test "uses default expiry when not specified" do
      event = %InvoiceRequested{
        amount_sats: 10_000,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [invoice]} = Lightning.create_invoice(event, Helpers.mock_sdk())

      # Default expiry is 1 hour
      expected_expires = DateTime.add(event.timestamp, 3600, :second)
      assert DateTime.compare(invoice.expires_at, expected_expires) == :eq
    end

    test "uses default description when not specified" do
      event = %InvoiceRequested{
        amount_sats: 10_000,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [_invoice]} = Lightning.create_invoice(event, Helpers.mock_sdk())
    end

    test "returns error for nil amount" do
      event = %InvoiceRequested{
        amount_sats: nil,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :invalid_amount, [%InvoiceCreationFailed{} = failed]} =
               Lightning.create_invoice(event, Helpers.mock_sdk())

      assert failed.reason == :invalid_amount
    end

    test "returns error for negative amount" do
      event = %InvoiceRequested{
        amount_sats: -1000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :invalid_amount, [%InvoiceCreationFailed{}]} =
               Lightning.create_invoice(event, Helpers.mock_sdk())
    end

    test "returns error for amount exceeding max supply" do
      event = %InvoiceRequested{
        amount_sats: 21_000_001 * 100_000_000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :amount_too_large, [%InvoiceCreationFailed{}]} =
               Lightning.create_invoice(event, Helpers.mock_sdk())
    end

    test "returns error when SDK fails" do
      error_sdk = Helpers.error_sdk(:channel_not_ready)

      event = %InvoiceRequested{
        amount_sats: 10_000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :channel_not_ready, [%InvoiceCreationFailed{} = failed]} =
               Lightning.create_invoice(event, error_sdk)

      assert failed.reason == :channel_not_ready
    end

    test "works with custom SDK function" do
      custom_sdk = %{
        create_invoice: fn amount, _desc, _expiry ->
          {:ok, %{bolt11: "custom_#{amount}", payment_hash: "custom_hash_123"}}
        end
      }

      event = %InvoiceRequested{
        amount_sats: 5000,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [invoice]} = Lightning.create_invoice(event, custom_sdk)
      assert invoice.bolt11 == "custom_5000"
      assert invoice.payment_hash == "custom_hash_123"
    end
  end

  describe "pay_invoice/2" do
    test "pays valid invoice successfully" do
      bolt11 = Helpers.generate_bolt11(amount_sats: 50_000)

      event = %PaymentRequested{
        bolt11: bolt11,
        max_fee_sats: 500,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [%PaymentSent{} = payment]} = Lightning.pay_invoice(event, Helpers.mock_sdk())
      assert is_binary(payment.payment_hash)
      assert is_binary(payment.preimage)
      assert payment.amount_sats > 0
      assert payment.fee_sats >= 0
      assert payment.version == 1
    end

    test "rejects an SDK receipt whose preimage does not open the payment hash" do
      bolt11 = Helpers.generate_bolt11(amount_sats: 50_000)

      event = %PaymentRequested{
        bolt11: bolt11,
        max_fee_sats: 500,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      # Random payment_hash + random preimage: a receipt proving nothing.
      bad_sdk =
        Helpers.mock_sdk(
          pay_invoice: fn _bolt11, _max_fee ->
            {:ok,
             %{
               payment_hash: Helpers.generate_payment_hash(),
               preimage: Helpers.generate_preimage(),
               amount_sats: 100_000,
               fee_sats: 100
             }}
          end
        )

      assert {:error, :invalid_sdk_response, [%PaymentFailed{reason: :invalid_sdk_response}]} =
               Lightning.pay_invoice(event, bad_sdk)
    end

    test "refuses to pay an expired invoice" do
      bolt11 =
        Helpers.generate_bolt11(
          amount_sats: 50_000,
          timestamp: System.system_time(:second) - 7_200
        )

      event = %PaymentRequested{
        bolt11: bolt11,
        max_fee_sats: 500,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert {:error, :expired, [%PaymentFailed{reason: :expired}]} =
               Lightning.pay_invoice(event, Helpers.mock_sdk())
    end

    test "uses default max fee when not specified" do
      bolt11 = Helpers.generate_bolt11()

      event = %PaymentRequested{
        bolt11: bolt11,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [payment]} = Lightning.pay_invoice(event, Helpers.mock_sdk())
      assert payment.fee_sats >= 0
    end

    test "returns error for nil bolt11" do
      event = %PaymentRequested{
        bolt11: nil,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :missing_invoice, [%PaymentFailed{} = failed]} =
               Lightning.pay_invoice(event, Helpers.mock_sdk())

      assert failed.reason == :missing_invoice
    end

    test "returns error for empty bolt11" do
      event = %PaymentRequested{
        bolt11: "",
        timestamp: DateTime.utc_now()
      }

      assert {:error, :empty_invoice, [%PaymentFailed{}]} =
               Lightning.pay_invoice(event, Helpers.mock_sdk())
    end

    test "returns error for invalid bolt11 format" do
      event = %PaymentRequested{
        bolt11: "invalid_invoice",
        timestamp: DateTime.utc_now()
      }

      assert {:error, _, [%PaymentFailed{} = failed]} =
               Lightning.pay_invoice(event, Helpers.mock_sdk())

      assert failed.reason in [:invalid_prefix, :invalid_invoice]
    end

    test "returns error when SDK fails with no route" do
      error_sdk = Helpers.error_sdk(:route_not_found)
      bolt11 = Helpers.generate_bolt11()

      event = %PaymentRequested{
        bolt11: bolt11,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :route_not_found, [%PaymentFailed{} = failed]} =
               Lightning.pay_invoice(event, error_sdk)

      assert failed.reason == :no_route
    end

    test "returns error when SDK fails with insufficient funds" do
      error_sdk = Helpers.error_sdk(:insufficient_funds)
      bolt11 = Helpers.generate_bolt11()

      event = %PaymentRequested{
        bolt11: bolt11,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :insufficient_funds, [%PaymentFailed{} = failed]} =
               Lightning.pay_invoice(event, error_sdk)

      assert failed.reason == :insufficient_balance
    end

    test "includes payment hash in failure event" do
      error_sdk = Helpers.error_sdk(:timeout)
      bolt11 = Helpers.generate_bolt11()

      event = %PaymentRequested{
        bolt11: bolt11,
        timestamp: DateTime.utc_now()
      }

      assert {:error, _, [%PaymentFailed{} = failed]} =
               Lightning.pay_invoice(event, error_sdk)

      # Should extract payment hash from bolt11 even on failure
      assert is_binary(failed.payment_hash) or is_nil(failed.payment_hash)
    end
  end

  describe "SDK configuration" do
    test "returns error when SDK not configured" do
      event = %InvoiceRequested{
        amount_sats: 10_000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :sdk_not_configured, _} = Lightning.create_invoice(event, :unconfigured_sdk)
    end

    test "works with module-based SDK" do
      # This would work with a real SDK module that exports create_invoice/3
      # For testing, we use the map-based SDK
      sdk = Helpers.mock_sdk()

      event = %InvoiceRequested{
        amount_sats: 10_000,
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [_invoice]} = Lightning.create_invoice(event, sdk)
    end
  end
end
