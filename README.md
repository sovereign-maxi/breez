# Breez

Stateless payment primitives wrapping the Breez SDK for Lightning Network and Liquid (USDT) payments.

Source: [github.com/sovereign-maxi/breez](https://github.com/sovereign-maxi/breez)

## Installation

Add `breez` to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:breez, path: "../breez"}
  ]
end
```

## Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                           breez                                 │
│                                                                 │
│  Events In                              Events Out              │
│  ──────────                             ──────────              │
│  InvoiceRequested ────►┌────────────┐──► InvoiceCreated         │
│                        │ Lightning  │──► InvoiceCreationFailed  │
│  PaymentRequested ────►│            │──► PaymentSent            │
│                        └────────────┘──► PaymentFailed          │
│                                                                 │
│  AddressRequested ────►┌────────────┐──► AddressCreated         │
│                        │   Liquid   │──► AddressCreationFailed  │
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

| Module | Purpose |
|--------|---------|
| `Breez.Lightning` | Lightning invoice creation and payment |
| `Breez.Liquid` | Liquid L-BTC / USDT address creation and send |
| `Breez.Swap` | Cross-channel swap quotes and execution |
| `Breez.Webhooks` | Translate SDK callbacks into domain events |
| `Breez.Invoice.Parser` | BOLT11 parsing, validation, expiry / network / amount inspection |
| `Breez.Invoice.Tracker` | In-memory tracker for pending invoices (per-user lookup, expiry sweep) |
| `Breez.Events` | Event structs (inputs, outputs, failures) |

## Usage

### Creating Lightning Invoices

```elixir
alias Breez.Lightning
alias Breez.Events.InvoiceRequested

# App provides SDK instance
sdk = get_sdk_instance()

request = %InvoiceRequested{
  amount_sats: 10_000,
  description: "Deposit to MyApp",
  expiry_seconds: 3600,
  timestamp: DateTime.utc_now()
}

case Lightning.create_invoice(request, sdk) do
  {:ok, [%InvoiceCreated{bolt11: invoice, payment_hash: hash}]} ->
    # Display invoice QR code to user
    # Track payment_hash for deposit confirmation
    {:ok, invoice}

  {:error, reason, [%InvoiceCreationFailed{reason: r}]} ->
    {:error, r}
end
```

### Sending Lightning Payments

```elixir
alias Breez.Lightning
alias Breez.Events.PaymentRequested

request = %PaymentRequested{
  bolt11: "lnbc100n1p...",
  max_fee_sats: 100,
  timestamp: DateTime.utc_now()
}

case Lightning.pay_invoice(request, sdk) do
  {:ok, [%PaymentSent{preimage: preimage, fee_sats: fee}]} ->
    # Payment successful
    {:ok, %{preimage: preimage, fee: fee}}

  {:error, reason, [%PaymentFailed{reason: r}]} ->
    # :no_route | :insufficient_balance | :timeout | :rejected
    {:error, r}
end
```

### Liquid/USDT Operations

```elixir
alias Breez.Liquid
alias Breez.Events.{AddressRequested, SendUsdtRequested}

# Create deposit address
request = %AddressRequested{
  asset: :usdt,
  timestamp: DateTime.utc_now()
}

{:ok, [%AddressCreated{address: addr}]} = Liquid.create_address(request, sdk)

# Send USDT
send_request = %SendUsdtRequested{
  address: "liquid_address...",
  amount: Decimal.new("100.00"),
  fee_rate: :normal,
  timestamp: DateTime.utc_now()
}

case Liquid.send_usdt(send_request, sdk) do
  {:ok, [%UsdtSent{txid: txid}]} ->
    {:ok, txid}

  {:error, reason, [%SendFailed{reason: r}]} ->
    {:error, r}
end
```

### Handling SDK Callbacks

```elixir
alias Breez.Events.{DepositReceived, DepositConfirmed}

# In your SDK callback handler
def handle_sdk_event(:payment_received, data) do
  event = %DepositReceived{
    payment_hash: data.payment_hash,
    amount_sats: data.amount_sats,
    channel: :lightning,
    timestamp: DateTime.utc_now()
  }

  # Process through your event system
  MyApp.EventRouter.route(event)
end

def handle_sdk_event(:payment_confirmed, data) do
  event = %DepositConfirmed{
    payment_hash: data.payment_hash,
    amount_sats: data.amount_sats,
    channel: :lightning,
    confirmations: data.confirmations,
    timestamp: DateTime.utc_now()
  }

  # Map to credits deposit
  MyApp.Credits.process_deposit(event)
end
```

### Invoice Parsing

```elixir
alias Breez.Invoice.Parser

# Parse a BOLT11 invoice
{:ok, parsed} = Parser.parse("lnbc100n1p...")
# => %{
#   amount_sats: 10_000,
#   payment_hash: "abc...",
#   description: "...",
#   expiry: 3600,
#   expires_at: ~U[...],
#   network: :mainnet,
#   ...
# }

# Format-level validation (bech32 shape, HRP, checksum)
:ok = Parser.validate("lnbc100n1p...")

# Quick inspections without a full parse
{:ok, 10_000} = Parser.amount_sats("lnbc100n1p...")
:mainnet      = Parser.network("lnbc100n1p...")
false         = Parser.expired?("lnbc100n1p...")
```

## Events

### Input Events

| Event | Description |
|-------|-------------|
| `InvoiceRequested` | Request to create Lightning invoice |
| `PaymentRequested` | Request to pay Lightning invoice |
| `AddressRequested` | Request Liquid address for deposits |
| `SendUsdtRequested` | Request to send USDT |
| `SwapRequested` | Request to swap between channels |
| `RefundRequested` | Request refund for failed payment |

### Output Events

| Event | Description |
|-------|-------------|
| `InvoiceCreated` | Lightning invoice created |
| `InvoiceCreationFailed` | Invoice creation failed |
| `PaymentSent` | Lightning payment succeeded |
| `PaymentFailed` | Lightning payment failed |
| `AddressCreated` | Liquid address created |
| `AddressCreationFailed` | Address creation failed |
| `UsdtSent` | USDT transaction broadcast |
| `SendFailed` | Send operation failed |
| `DepositReceived` | Incoming payment detected |
| `DepositConfirmed` | Incoming payment confirmed |
| `WithdrawalConfirmed` | Outgoing payment confirmed |
| `SwapQuoteReceived` | Swap quote returned |
| `SwapInitiated` | Swap execution started |
| `SwapCompleted` | Swap completed successfully |
| `SwapFailed` | Swap failed |
| `RefundProcessed` | Refund processed successfully |
| `RefundFailed` | Refund failed |

## Architecture

Breez is **stateless** - apps manage their own:

- Breez SDK instance and lifecycle
- Webhook/callback handlers
- Payment tracking and reconciliation
- Invoice expiry management

Example app integration:

```elixir
defmodule MyApp.Payments do
  use GenServer

  def init(_) do
    # Initialize SDK
    {:ok, sdk} = BreezSDK.connect(config())

    # Register callback handler
    BreezSDK.set_event_listener(sdk, &handle_event/1)

    {:ok, %{sdk: sdk}}
  end

  def create_deposit_invoice(user_id, amount_sats) do
    request = %InvoiceRequested{
      amount_sats: amount_sats,
      description: "Deposit for #{user_id}",
      expiry_seconds: 3600,
      timestamp: DateTime.utc_now()
    }

    case Breez.Lightning.create_invoice(request, get_sdk()) do
      {:ok, [invoice]} ->
        # Track invoice for user
        :ets.insert(:pending_deposits, {invoice.payment_hash, user_id})
        {:ok, invoice.bolt11}

      {:error, _, _} = err ->
        err
    end
  end

  defp handle_event(%{type: :payment_received} = event) do
    # Look up user for this payment
    case :ets.lookup(:pending_deposits, event.payment_hash) do
      [{_, user_id}] ->
        MyApp.Credits.credit_deposit(user_id, event.amount_sats)

      [] ->
        Logger.warning("Unknown payment received: #{event.payment_hash}")
    end
  end
end
```

## Development

### Pre-commit Hook

```bash
# Enable pre-commit hooks (format, credo, tests, dialyzer)
git config core.hooksPath hooks
```

### Testing

```bash
# Run tests
mix test

# Run with coverage
mix coveralls

# Check code style
mix credo --strict
```

## Dependencies

```elixir
defp deps do
  [
    {:core, path: "../core"},
    {:jason, "~> 1.4"},
    {:decimal, "~> 3.0"},
    {:telemetry, "~> 1.3"}
  ]
end
```

## License

MIT. See [LICENSE](LICENSE).
