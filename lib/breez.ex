defmodule Breez do
  @moduledoc """
  Stateless payment primitives wrapping the Breez SDK for Lightning Network
  and USDT (Liquid) payments.

  Apps instantiate and manage their own SDK connections. This package provides
  pure functions that transform input events into output events following the
  handler pattern:

      @spec handle(input_event, context) :: {:ok, [output_event]} | {:error, reason, [output_event]}

  ## Overview

  ```
  ┌─────────────────────────────────────────────────────────────────┐
  │                           breez                                 │
  │                                                                 │
  │  Events In                              Events Out              │
  │  ──────────                             ──────────              │
  │  InvoiceRequested ────►┌────────────┐──► InvoiceCreated         │
  │                        │ Lightning  │                           │
  │  PaymentRequested ────►│            │──► PaymentSent            │
  │                        └────────────┘──► PaymentFailed          │
  │                                                                 │
  │  AddressRequested ────►┌────────────┐──► AddressCreated         │
  │                        │   Liquid   │                           │
  │  SendUsdtRequested ───►│            │──► UsdtSent               │
  │                        └────────────┘──► SendFailed             │
  │                                                                 │
  │  SDK Callback ────────►┌────────────┐──► DepositConfirmed       │
  │  (from app)            │  Webhooks  │──► WithdrawalConfirmed    │
  │                        └────────────┘                           │
  │                                                                 │
  │  (Stateless - app manages SDK instance and callbacks)           │
  └─────────────────────────────────────────────────────────────────┘
  ```

  ## Modules

  - **Breez.Events** - Event structs for Lightning, Liquid, Swaps, and Webhooks
  - **Breez.Lightning** - Lightning Network operations (invoices, payments)
  - **Breez.Liquid** - Liquid Network / USDT operations
  - **Breez.Swap** - Cross-channel swap operations
  - **Breez.Invoice.Parser** - BOLT11 invoice parsing and validation
  - **Breez.Invoice.Tracker** - Track pending invoices for user attribution
  - **Breez.Webhooks** - Transform SDK callbacks into events

  ## Usage

      # Parse a BOLT11 invoice
      {:ok, parsed} = Breez.Invoice.Parser.parse(bolt11)

      # Create a Lightning invoice (with mock SDK)
      event = %Breez.Events.InvoiceRequested{
        amount_sats: 100_000,
        description: "Deposit",
        timestamp: DateTime.utc_now()
      }
      {:ok, [invoice_created]} = Breez.Lightning.create_invoice(event, sdk)

      # Handle SDK callbacks
      {:ok, events} = Breez.Webhooks.handle_callback(callback, DateTime.utc_now())
  """
end
