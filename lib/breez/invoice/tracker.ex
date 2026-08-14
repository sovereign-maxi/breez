defmodule Breez.Invoice.Tracker do
  @moduledoc """
  Tracks pending invoices for user attribution.

  When an invoice is paid, we need to know which user to credit.
  This module provides pure functions for state management - apps manage persistence.

  ## State Structure

  The tracker state is a map from payment hash to invoice info:

      %{
        "abc123..." => %{
          pubkey_hash: "user_123",
          amount_sats: 100_000,
          reference: "order_456",
          created_at: ~U[2024-01-15 10:30:00Z],
          expires_at: ~U[2024-01-15 11:30:00Z]
        }
      }

  ## Usage

      state = %{}
      state = Breez.Invoice.Tracker.track(state, payment_hash, invoice_info)
      {:ok, pubkey_hash, reference} = Breez.Invoice.Tracker.lookup(state, payment_hash)
      state = Breez.Invoice.Tracker.remove(state, payment_hash)
  """

  @type pending_invoice :: %{
          pubkey_hash: String.t(),
          amount_sats: non_neg_integer(),
          reference: String.t() | nil,
          created_at: DateTime.t(),
          expires_at: DateTime.t()
        }

  @type tracker_state :: %{optional(String.t()) => pending_invoice()}

  # --- State Management ---

  @doc """
  Creates a new empty tracker state.

  ## Examples

      iex> state = Breez.Invoice.Tracker.new()
      iex> map_size(state)
      0
  """
  @spec new() :: tracker_state()
  def new, do: %{}

  @doc """
  Records a pending invoice for tracking.

  ## Parameters
  - `state` - Current tracker state
  - `payment_hash` - The payment hash to track
  - `invoice_info` - Invoice details including pubkey_hash

  ## Returns
  Updated tracker state

  ## Examples

      iex> state = Breez.Invoice.Tracker.new()
      iex> info = %{pubkey_hash: "user_123", amount_sats: 100_000,
      ...>          created_at: DateTime.utc_now(), expires_at: DateTime.utc_now()}
      iex> state = Breez.Invoice.Tracker.track(state, "hash123", info)
      iex> map_size(state)
      1
  """
  @spec track(tracker_state(), String.t(), map()) :: tracker_state()
  def track(state, payment_hash, invoice_info) do
    Map.put(state, payment_hash, %{
      pubkey_hash: invoice_info.pubkey_hash,
      amount_sats: invoice_info.amount_sats,
      reference: Map.get(invoice_info, :reference),
      created_at: invoice_info.created_at,
      expires_at: invoice_info.expires_at
    })
  end

  @doc """
  Looks up the user for a payment hash.

  ## Returns
  - `{:ok, pubkey_hash, reference}` - Found
  - `{:error, :not_found}` - Unknown payment hash

  ## Examples

      iex> state = %{"hash123" => %{pubkey_hash: "user_1", reference: "order_1",
      ...>                          amount_sats: 1000, created_at: ~U[2024-01-01 00:00:00Z],
      ...>                          expires_at: ~U[2024-01-01 01:00:00Z]}}
      iex> Breez.Invoice.Tracker.lookup(state, "hash123")
      {:ok, "user_1", "order_1"}
  """
  @spec lookup(tracker_state(), String.t()) ::
          {:ok, String.t(), String.t() | nil} | {:error, :not_found}
  def lookup(state, payment_hash) do
    case Map.get(state, payment_hash) do
      nil -> {:error, :not_found}
      %{pubkey_hash: pubkey_hash, reference: ref} -> {:ok, pubkey_hash, ref}
    end
  end

  @doc """
  Gets the full invoice info for a payment hash.

  ## Returns
  - `{:ok, pending_invoice}` - Found
  - `{:error, :not_found}` - Unknown payment hash
  """
  @spec get(tracker_state(), String.t()) :: {:ok, pending_invoice()} | {:error, :not_found}
  def get(state, payment_hash) do
    case Map.get(state, payment_hash) do
      nil -> {:error, :not_found}
      info -> {:ok, info}
    end
  end

  @doc """
  Removes a tracked invoice (after payment or expiry).

  ## Examples

      iex> state = %{"hash123" => %{pubkey_hash: "user_1", reference: nil,
      ...>                          amount_sats: 1000, created_at: ~U[2024-01-01 00:00:00Z],
      ...>                          expires_at: ~U[2024-01-01 01:00:00Z]}}
      iex> state = Breez.Invoice.Tracker.remove(state, "hash123")
      iex> map_size(state)
      0
  """
  @spec remove(tracker_state(), String.t()) :: tracker_state()
  def remove(state, payment_hash) do
    Map.delete(state, payment_hash)
  end

  @doc """
  Removes all expired invoices.

  ## Examples

      iex> now = DateTime.utc_now()
      iex> expired = DateTime.add(now, -3600, :second)
      iex> valid = DateTime.add(now, 3600, :second)
      iex> state = %{
      ...>   "expired" => %{pubkey_hash: "u1", amount_sats: 1000, reference: nil,
      ...>                  created_at: expired, expires_at: expired},
      ...>   "valid" => %{pubkey_hash: "u2", amount_sats: 2000, reference: nil,
      ...>                created_at: now, expires_at: valid}
      ...> }
      iex> state = Breez.Invoice.Tracker.cleanup_expired(state, now)
      iex> map_size(state)
      1
  """
  @spec cleanup_expired(tracker_state(), DateTime.t()) :: tracker_state()
  def cleanup_expired(state, now \\ DateTime.utc_now()) do
    state
    |> Enum.reject(fn {_hash, info} ->
      DateTime.compare(now, info.expires_at) == :gt
    end)
    |> Map.new()
  end

  @doc """
  Gets all pending invoices for a user.

  ## Examples

      iex> now = DateTime.utc_now()
      iex> state = %{
      ...>   "h1" => %{pubkey_hash: "user_1", amount_sats: 1000, reference: nil,
      ...>            created_at: now, expires_at: now},
      ...>   "h2" => %{pubkey_hash: "user_2", amount_sats: 2000, reference: nil,
      ...>            created_at: now, expires_at: now}
      ...> }
      iex> invoices = Breez.Invoice.Tracker.for_user(state, "user_1")
      iex> length(invoices)
      1
  """
  @spec for_user(tracker_state(), String.t()) :: [pending_invoice()]
  def for_user(state, pubkey_hash) do
    state
    |> Enum.filter(fn {_hash, info} -> info.pubkey_hash == pubkey_hash end)
    |> Enum.map(fn {_hash, info} -> info end)
  end

  @doc """
  Gets all pending invoice payment hashes for a user.
  """
  @spec hashes_for_user(tracker_state(), String.t()) :: [String.t()]
  def hashes_for_user(state, pubkey_hash) do
    state
    |> Enum.filter(fn {_hash, info} -> info.pubkey_hash == pubkey_hash end)
    |> Enum.map(fn {hash, _info} -> hash end)
  end

  @doc """
  Counts pending invoices.
  """
  @spec count(tracker_state()) :: non_neg_integer()
  def count(state), do: map_size(state)

  @doc """
  Counts pending invoices for a user.
  """
  @spec count_for_user(tracker_state(), String.t()) :: non_neg_integer()
  def count_for_user(state, pubkey_hash) do
    state
    |> Enum.count(fn {_hash, info} -> info.pubkey_hash == pubkey_hash end)
  end
end
