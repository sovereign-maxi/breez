defmodule Breez.Events do
  @moduledoc """
  Event structs for Breez payment operations.

  All events follow the platform convention with `timestamp` and `version` fields.
  """

  # --- Lightning Events ---

  defmodule InvoiceRequested do
    @moduledoc "Request to create Lightning invoice"
    @type t :: %__MODULE__{
            amount_sats: non_neg_integer(),
            description: String.t() | nil,
            expiry_seconds: non_neg_integer() | nil,
            pubkey_hash: String.t() | nil,
            reference: String.t() | nil,
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :amount_sats]
    defstruct [
      :amount_sats,
      :description,
      :expiry_seconds,
      :pubkey_hash,
      :reference,
      :timestamp,
      version: 1
    ]
  end

  defmodule InvoiceCreated do
    @moduledoc "Lightning invoice created"
    @type t :: %__MODULE__{
            bolt11: String.t(),
            payment_hash: String.t(),
            amount_sats: non_neg_integer(),
            expires_at: DateTime.t(),
            pubkey_hash: String.t() | nil,
            reference: String.t() | nil,
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :amount_sats, :bolt11, :payment_hash]
    defstruct [
      :bolt11,
      :payment_hash,
      :amount_sats,
      :expires_at,
      :pubkey_hash,
      :reference,
      :timestamp,
      version: 1
    ]
  end

  defmodule InvoiceCreationFailed do
    @moduledoc "Invoice creation failed"
    @type t :: %__MODULE__{
            amount_sats: non_neg_integer(),
            reason: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [:amount_sats, :reason, :timestamp, version: 1]
  end

  defmodule PaymentRequested do
    @moduledoc "Request to pay Lightning invoice"
    @type t :: %__MODULE__{
            bolt11: String.t(),
            max_fee_sats: non_neg_integer() | nil,
            pubkey_hash: String.t() | nil,
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :bolt11]
    defstruct [:bolt11, :max_fee_sats, :pubkey_hash, :timestamp, version: 1]
  end

  defmodule PaymentSent do
    @moduledoc "Lightning payment succeeded"
    @type t :: %__MODULE__{
            payment_hash: String.t(),
            preimage: String.t(),
            amount_sats: non_neg_integer(),
            fee_sats: non_neg_integer(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :amount_sats, :payment_hash]
    defstruct [:payment_hash, :preimage, :amount_sats, :fee_sats, :timestamp, version: 1]
  end

  defmodule PaymentFailed do
    @moduledoc "Lightning payment failed"
    @type t :: %__MODULE__{
            payment_hash: String.t() | nil,
            reason: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [:payment_hash, :reason, :timestamp, version: 1]
  end

  # --- Liquid/USDT Events ---

  defmodule AddressRequested do
    @moduledoc "Request Liquid address for deposits"
    @type t :: %__MODULE__{
            asset: atom(),
            pubkey_hash: String.t() | nil,
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [:asset, :pubkey_hash, :timestamp, version: 1]
  end

  defmodule AddressCreated do
    @moduledoc "Liquid address created"
    @type t :: %__MODULE__{
            address: String.t(),
            asset: atom(),
            pubkey_hash: String.t() | nil,
            expires_at: DateTime.t(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :address]
    defstruct [:address, :asset, :pubkey_hash, :expires_at, :timestamp, version: 1]
  end

  defmodule AddressCreationFailed do
    @moduledoc "Address creation failed"
    @type t :: %__MODULE__{
            asset: atom(),
            reason: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [:asset, :reason, :timestamp, version: 1]
  end

  defmodule SendUsdtRequested do
    @moduledoc "Request to send USDT"
    @type t :: %__MODULE__{
            address: String.t(),
            amount: Decimal.t(),
            fee_rate: atom(),
            pubkey_hash: String.t() | nil,
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :address]
    defstruct [:address, :amount, :fee_rate, :pubkey_hash, :timestamp, version: 1]
  end

  defmodule UsdtSent do
    @moduledoc "USDT transaction broadcast"
    @type t :: %__MODULE__{
            txid: String.t(),
            address: String.t(),
            amount: Decimal.t(),
            fee: Decimal.t(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :address]
    defstruct [:txid, :address, :amount, :fee, :timestamp, version: 1]
  end

  defmodule SendFailed do
    @moduledoc "Send operation failed"
    @type t :: %__MODULE__{
            destination: String.t() | nil,
            amount: Decimal.t() | nil,
            reason: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [:destination, :amount, :reason, :timestamp, version: 1]
  end

  # --- Refund Events ---

  defmodule RefundRequested do
    @moduledoc "Request refund for failed payment"
    @type t :: %__MODULE__{
            payment_hash: String.t(),
            pubkey_hash: String.t(),
            reason: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :payment_hash]
    defstruct [:payment_hash, :pubkey_hash, :reason, :timestamp, version: 1]
  end

  defmodule RefundProcessed do
    @moduledoc "Refund processed successfully"
    @type t :: %__MODULE__{
            payment_hash: String.t(),
            pubkey_hash: String.t(),
            amount_sats: non_neg_integer(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :payment_hash, :amount_sats]
    defstruct [:payment_hash, :pubkey_hash, :amount_sats, :timestamp, version: 1]
  end

  defmodule RefundFailed do
    @moduledoc "Refund failed"
    @type t :: %__MODULE__{
            payment_hash: String.t(),
            reason: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :payment_hash]
    defstruct [:payment_hash, :reason, :timestamp, version: 1]
  end

  # --- Webhook/Callback Events (from SDK) ---

  defmodule DepositReceived do
    @moduledoc "Incoming payment detected (from SDK callback)"
    @type t :: %__MODULE__{
            payment_hash: String.t(),
            amount_sats: non_neg_integer(),
            channel: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :payment_hash, :amount_sats]
    defstruct [:payment_hash, :amount_sats, :channel, :timestamp, version: 1]
  end

  defmodule DepositConfirmed do
    @moduledoc "Incoming payment confirmed"
    @type t :: %__MODULE__{
            payment_hash: String.t(),
            amount_sats: non_neg_integer(),
            channel: atom(),
            confirmations: non_neg_integer(),
            fee_sats: non_neg_integer() | nil,
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :payment_hash, :amount_sats]
    defstruct [
      :payment_hash,
      :amount_sats,
      :channel,
      :confirmations,
      :fee_sats,
      :timestamp,
      version: 1
    ]
  end

  defmodule WithdrawalConfirmed do
    @moduledoc "Outgoing payment confirmed"
    @type t :: %__MODULE__{
            payment_hash: String.t(),
            amount_sats: non_neg_integer(),
            fee_sats: non_neg_integer(),
            channel: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :payment_hash, :amount_sats]
    defstruct [:payment_hash, :amount_sats, :fee_sats, :channel, :timestamp, version: 1]
  end

  # --- Swap Events ---

  defmodule SwapRequested do
    @moduledoc "Request to swap between channels"
    @type t :: %__MODULE__{
            from_channel: atom(),
            to_channel: atom(),
            amount_sats: non_neg_integer(),
            pubkey_hash: String.t() | nil,
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp, :amount_sats]
    defstruct [:from_channel, :to_channel, :amount_sats, :pubkey_hash, :timestamp, version: 1]
  end

  defmodule SwapQuoteReceived do
    @moduledoc "Swap quote from SDK"
    @type t :: %__MODULE__{
            from_channel: atom(),
            to_channel: atom(),
            send_amount: non_neg_integer(),
            receive_amount: non_neg_integer(),
            fee_sats: non_neg_integer(),
            expires_at: DateTime.t(),
            quote_id: String.t(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [
      :from_channel,
      :to_channel,
      :send_amount,
      :receive_amount,
      :fee_sats,
      :expires_at,
      :quote_id,
      :timestamp,
      version: 1
    ]
  end

  defmodule SwapInitiated do
    @moduledoc "Swap transaction initiated"
    @type t :: %__MODULE__{
            swap_id: String.t(),
            from_channel: atom(),
            to_channel: atom(),
            send_amount: non_neg_integer(),
            fee_sats: non_neg_integer(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [
      :swap_id,
      :from_channel,
      :to_channel,
      :send_amount,
      :fee_sats,
      :timestamp,
      version: 1
    ]
  end

  defmodule SwapCompleted do
    @moduledoc "Swap completed successfully"
    @type t :: %__MODULE__{
            swap_id: String.t(),
            from_channel: atom(),
            to_channel: atom(),
            sent_amount: non_neg_integer(),
            received_amount: non_neg_integer(),
            fee_sats: non_neg_integer(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [
      :swap_id,
      :from_channel,
      :to_channel,
      :sent_amount,
      :received_amount,
      :fee_sats,
      :timestamp,
      version: 1
    ]
  end

  defmodule SwapFailed do
    @moduledoc "Swap failed"
    @type t :: %__MODULE__{
            swap_id: String.t() | nil,
            reason: atom(),
            timestamp: DateTime.t(),
            version: pos_integer()
          }
    @enforce_keys [:timestamp]
    defstruct [:swap_id, :reason, :timestamp, version: 1]
  end
end
