defmodule Breez.Invoice.TrackerTest do
  use ExUnit.Case, async: true

  alias Breez.Invoice.Tracker
  alias Breez.Test.Helpers

  describe "new/0" do
    test "creates empty tracker state" do
      state = Tracker.new()
      assert state == %{}
      assert Tracker.count(state) == 0
    end
  end

  describe "track/3" do
    test "adds invoice to tracker" do
      state = Tracker.new()
      payment_hash = Helpers.generate_payment_hash()
      pubkey_hash = Helpers.generate_pubkey_hash()
      now = DateTime.utc_now()

      info = %{
        pubkey_hash: pubkey_hash,
        amount_sats: Faker.random_between(1000, 100_000),
        reference: "order_#{Faker.random_between(1, 1000)}",
        created_at: now,
        expires_at: DateTime.add(now, 3600, :second)
      }

      state = Tracker.track(state, payment_hash, info)

      assert Tracker.count(state) == 1
      assert {:ok, ^pubkey_hash, _} = Tracker.lookup(state, payment_hash)
    end

    test "tracks multiple invoices" do
      state = Tracker.new()
      now = DateTime.utc_now()

      state =
        Enum.reduce(1..5, state, fn _, acc ->
          info = %{
            pubkey_hash: Helpers.generate_pubkey_hash(),
            amount_sats: Faker.random_between(1000, 100_000),
            created_at: now,
            expires_at: DateTime.add(now, 3600, :second)
          }

          Tracker.track(acc, Helpers.generate_payment_hash(), info)
        end)

      assert Tracker.count(state) == 5
    end

    test "updates existing invoice" do
      state = Tracker.new()
      payment_hash = Helpers.generate_payment_hash()
      now = DateTime.utc_now()

      info1 = %{
        pubkey_hash: "user_1",
        amount_sats: 1000,
        created_at: now,
        expires_at: DateTime.add(now, 3600, :second)
      }

      info2 = %{
        pubkey_hash: "user_2",
        amount_sats: 2000,
        created_at: now,
        expires_at: DateTime.add(now, 7200, :second)
      }

      state = Tracker.track(state, payment_hash, info1)
      state = Tracker.track(state, payment_hash, info2)

      assert Tracker.count(state) == 1
      assert {:ok, "user_2", _} = Tracker.lookup(state, payment_hash)
    end

    test "handles nil reference" do
      state = Tracker.new()
      payment_hash = Helpers.generate_payment_hash()
      now = DateTime.utc_now()

      info = %{
        pubkey_hash: Helpers.generate_pubkey_hash(),
        amount_sats: 1000,
        created_at: now,
        expires_at: DateTime.add(now, 3600, :second)
      }

      state = Tracker.track(state, payment_hash, info)
      assert {:ok, _, nil} = Tracker.lookup(state, payment_hash)
    end
  end

  describe "lookup/2" do
    test "returns user info for tracked invoice" do
      state = Tracker.new()
      payment_hash = Helpers.generate_payment_hash()
      pubkey_hash = Helpers.generate_pubkey_hash()
      reference = "ref_#{Faker.random_between(1, 1000)}"
      now = DateTime.utc_now()

      info = %{
        pubkey_hash: pubkey_hash,
        amount_sats: 5000,
        reference: reference,
        created_at: now,
        expires_at: DateTime.add(now, 3600, :second)
      }

      state = Tracker.track(state, payment_hash, info)

      assert {:ok, ^pubkey_hash, ^reference} = Tracker.lookup(state, payment_hash)
    end

    test "returns error for unknown payment hash" do
      state = Tracker.new()
      assert {:error, :not_found} = Tracker.lookup(state, "unknown_hash")
    end
  end

  describe "get/2" do
    test "returns full invoice info" do
      state = Tracker.new()
      payment_hash = Helpers.generate_payment_hash()
      now = DateTime.utc_now()

      info = %{
        pubkey_hash: "user_123",
        amount_sats: 10_000,
        reference: "order_456",
        created_at: now,
        expires_at: DateTime.add(now, 3600, :second)
      }

      state = Tracker.track(state, payment_hash, info)

      assert {:ok, retrieved} = Tracker.get(state, payment_hash)
      assert retrieved.pubkey_hash == "user_123"
      assert retrieved.amount_sats == 10_000
      assert retrieved.reference == "order_456"
    end

    test "returns error for unknown payment hash" do
      state = Tracker.new()
      assert {:error, :not_found} = Tracker.get(state, "unknown")
    end
  end

  describe "remove/2" do
    test "removes tracked invoice" do
      state = Tracker.new()
      payment_hash = Helpers.generate_payment_hash()
      now = DateTime.utc_now()

      info = %{
        pubkey_hash: "user_123",
        amount_sats: 1000,
        created_at: now,
        expires_at: DateTime.add(now, 3600, :second)
      }

      state = Tracker.track(state, payment_hash, info)
      assert Tracker.count(state) == 1

      state = Tracker.remove(state, payment_hash)
      assert Tracker.count(state) == 0
      assert {:error, :not_found} = Tracker.lookup(state, payment_hash)
    end

    test "handles removing non-existent invoice" do
      state = Tracker.new()
      state = Tracker.remove(state, "non_existent")
      assert Tracker.count(state) == 0
    end
  end

  describe "cleanup_expired/2" do
    test "removes expired invoices" do
      now = DateTime.utc_now()
      expired_time = DateTime.add(now, -3600, :second)
      valid_time = DateTime.add(now, 3600, :second)

      state = %{
        "expired_1" => %{
          pubkey_hash: "user_1",
          amount_sats: 1000,
          reference: nil,
          created_at: expired_time,
          expires_at: expired_time
        },
        "expired_2" => %{
          pubkey_hash: "user_2",
          amount_sats: 2000,
          reference: nil,
          created_at: expired_time,
          expires_at: expired_time
        },
        "valid" => %{
          pubkey_hash: "user_3",
          amount_sats: 3000,
          reference: nil,
          created_at: now,
          expires_at: valid_time
        }
      }

      cleaned = Tracker.cleanup_expired(state, now)

      assert Tracker.count(cleaned) == 1
      assert {:ok, "user_3", _} = Tracker.lookup(cleaned, "valid")
      assert {:error, :not_found} = Tracker.lookup(cleaned, "expired_1")
    end

    test "keeps all invoices when none are expired" do
      now = DateTime.utc_now()
      valid_time = DateTime.add(now, 3600, :second)

      state = %{
        "hash_1" => %{
          pubkey_hash: "user_1",
          amount_sats: 1000,
          reference: nil,
          created_at: now,
          expires_at: valid_time
        },
        "hash_2" => %{
          pubkey_hash: "user_2",
          amount_sats: 2000,
          reference: nil,
          created_at: now,
          expires_at: valid_time
        }
      }

      cleaned = Tracker.cleanup_expired(state, now)
      assert Tracker.count(cleaned) == 2
    end

    test "uses current time by default" do
      now = DateTime.utc_now()
      expired_time = DateTime.add(now, -3600, :second)

      state = %{
        "expired" => %{
          pubkey_hash: "user_1",
          amount_sats: 1000,
          reference: nil,
          created_at: expired_time,
          expires_at: expired_time
        }
      }

      cleaned = Tracker.cleanup_expired(state)
      assert Tracker.count(cleaned) == 0
    end
  end

  describe "for_user/2" do
    test "returns all invoices for a user" do
      now = DateTime.utc_now()
      expires = DateTime.add(now, 3600, :second)

      state = %{
        "hash_1" => %{
          pubkey_hash: "user_a",
          amount_sats: 1000,
          reference: nil,
          created_at: now,
          expires_at: expires
        },
        "hash_2" => %{
          pubkey_hash: "user_a",
          amount_sats: 2000,
          reference: nil,
          created_at: now,
          expires_at: expires
        },
        "hash_3" => %{
          pubkey_hash: "user_b",
          amount_sats: 3000,
          reference: nil,
          created_at: now,
          expires_at: expires
        }
      }

      user_a_invoices = Tracker.for_user(state, "user_a")

      assert length(user_a_invoices) == 2
      assert Enum.all?(user_a_invoices, &(&1.pubkey_hash == "user_a"))
    end

    test "returns empty list for user with no invoices" do
      state = Tracker.new()
      assert Tracker.for_user(state, "unknown_user") == []
    end
  end

  describe "hashes_for_user/2" do
    test "returns payment hashes for a user" do
      now = DateTime.utc_now()
      expires = DateTime.add(now, 3600, :second)

      state = %{
        "hash_1" => %{
          pubkey_hash: "user_a",
          amount_sats: 1000,
          reference: nil,
          created_at: now,
          expires_at: expires
        },
        "hash_2" => %{
          pubkey_hash: "user_a",
          amount_sats: 2000,
          reference: nil,
          created_at: now,
          expires_at: expires
        }
      }

      hashes = Tracker.hashes_for_user(state, "user_a")

      assert length(hashes) == 2
      assert "hash_1" in hashes
      assert "hash_2" in hashes
    end
  end

  describe "count_for_user/2" do
    test "counts invoices for a specific user" do
      now = DateTime.utc_now()
      expires = DateTime.add(now, 3600, :second)

      state = %{
        "h1" => %{
          pubkey_hash: "user_a",
          amount_sats: 1000,
          reference: nil,
          created_at: now,
          expires_at: expires
        },
        "h2" => %{
          pubkey_hash: "user_a",
          amount_sats: 2000,
          reference: nil,
          created_at: now,
          expires_at: expires
        },
        "h3" => %{
          pubkey_hash: "user_b",
          amount_sats: 3000,
          reference: nil,
          created_at: now,
          expires_at: expires
        }
      }

      assert Tracker.count_for_user(state, "user_a") == 2
      assert Tracker.count_for_user(state, "user_b") == 1
      assert Tracker.count_for_user(state, "user_c") == 0
    end
  end
end
