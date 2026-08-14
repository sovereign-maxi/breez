defmodule Breez.SwapTest do
  use ExUnit.Case, async: true

  alias Breez.Events.{
    SwapFailed,
    SwapInitiated,
    SwapQuoteReceived,
    SwapRequested
  }

  alias Breez.Swap
  alias Breez.Test.Helpers

  describe "get_quote/2" do
    test "gets quote for lightning to liquid swap" do
      amount = Faker.random_between(10_000, 1_000_000)

      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: amount,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      assert {:ok, [%SwapQuoteReceived{} = quote]} = Swap.get_quote(event, Helpers.mock_sdk())
      assert quote.from_channel == :lightning
      assert quote.to_channel == :liquid
      assert quote.send_amount == amount
      assert quote.receive_amount < amount
      assert quote.fee_sats > 0
      assert is_binary(quote.quote_id)
      assert %DateTime{} = quote.expires_at
      assert quote.version == 1
    end

    test "rejects a quote promising more than the send amount" do
      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: 100_000,
        pubkey_hash: Helpers.generate_pubkey_hash(),
        timestamp: DateTime.utc_now()
      }

      bad_sdk =
        Helpers.mock_sdk(
          get_swap_quote: fn _from, _to, amount ->
            {:ok,
             %{
               id: Helpers.generate_quote_id(),
               receive_amount: amount + 1_000,
               fee_sats: 0,
               expires_at: DateTime.add(DateTime.utc_now(), 600, :second)
             }}
          end
        )

      assert {:error, :invalid_sdk_response, []} = Swap.get_quote(event, bad_sdk)
    end

    test "gets quote for all supported swap directions" do
      supported_swaps = Swap.supported_swaps()

      for {from, to} <- supported_swaps do
        event = %SwapRequested{
          from_channel: from,
          to_channel: to,
          amount_sats: 100_000,
          timestamp: DateTime.utc_now()
        }

        assert {:ok, [quote]} = Swap.get_quote(event, Helpers.mock_sdk())
        assert quote.from_channel == from
        assert quote.to_channel == to
      end
    end

    test "returns error for same channel swap" do
      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :lightning,
        amount_sats: 100_000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :same_channel, []} = Swap.get_quote(event, Helpers.mock_sdk())
    end

    test "returns error for unsupported direction" do
      # Assuming some direction is not supported
      event = %SwapRequested{
        from_channel: :invalid,
        to_channel: :lightning,
        amount_sats: 100_000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :unsupported_direction, []} = Swap.get_quote(event, Helpers.mock_sdk())
    end

    test "returns error for zero amount" do
      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: 0,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :invalid_amount, []} = Swap.get_quote(event, Helpers.mock_sdk())
    end

    test "returns error for negative amount" do
      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: -1000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :invalid_amount, []} = Swap.get_quote(event, Helpers.mock_sdk())
    end

    test "returns error for nil amount" do
      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: nil,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :invalid_amount, []} = Swap.get_quote(event, Helpers.mock_sdk())
    end

    test "returns error when SDK fails" do
      error_sdk = Helpers.error_sdk(:no_liquidity)

      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: 100_000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :no_liquidity, []} = Swap.get_quote(event, error_sdk)
    end
  end

  describe "execute/2" do
    test "executes swap with valid quote" do
      now = DateTime.utc_now()

      quote = %SwapQuoteReceived{
        from_channel: :lightning,
        to_channel: :liquid,
        send_amount: 100_000,
        receive_amount: 99_000,
        fee_sats: 1000,
        expires_at: DateTime.add(now, 600, :second),
        quote_id: Helpers.generate_quote_id(),
        timestamp: now,
        version: 1
      }

      assert {:ok, [%SwapInitiated{} = swap]} = Swap.execute(quote, Helpers.mock_sdk())
      assert is_binary(swap.swap_id)
      assert swap.from_channel == :lightning
      assert swap.to_channel == :liquid
      assert swap.send_amount == 100_000
      assert swap.fee_sats == 1000
      assert swap.version == 1
    end

    test "returns error for expired quote" do
      expired_time = DateTime.add(DateTime.utc_now(), -600, :second)

      quote = %SwapQuoteReceived{
        from_channel: :lightning,
        to_channel: :liquid,
        send_amount: 100_000,
        receive_amount: 99_000,
        fee_sats: 1000,
        expires_at: expired_time,
        quote_id: Helpers.generate_quote_id(),
        timestamp: DateTime.add(expired_time, -600, :second),
        version: 1
      }

      assert {:error, :expired, [%SwapFailed{} = failed]} = Swap.execute(quote, Helpers.mock_sdk())
      assert failed.reason == :expired
      assert is_nil(failed.swap_id)
    end

    test "returns error when SDK fails" do
      error_sdk = Helpers.error_sdk(:swap_rejected)
      now = DateTime.utc_now()

      quote = %SwapQuoteReceived{
        from_channel: :lightning,
        to_channel: :liquid,
        send_amount: 100_000,
        receive_amount: 99_000,
        fee_sats: 1000,
        expires_at: DateTime.add(now, 600, :second),
        quote_id: Helpers.generate_quote_id(),
        timestamp: now,
        version: 1
      }

      assert {:error, :swap_rejected, [%SwapFailed{} = failed]} = Swap.execute(quote, error_sdk)
      assert failed.reason == :rejected
    end
  end

  describe "check_status/2" do
    test "returns completed swap status" do
      swap_id = Helpers.generate_swap_id()

      assert {:ok, [completed]} = Swap.check_status(swap_id, Helpers.mock_sdk())
      assert completed.__struct__ in [Breez.Events.SwapCompleted, Breez.Events.SwapFailed]
    end

    test "handles pending status" do
      pending_sdk = %{
        check_swap_status: fn _id -> {:ok, %{status: :pending}} end
      }

      assert {:ok, []} = Swap.check_status("swap_123", pending_sdk)
    end

    test "handles failed status" do
      failed_sdk = %{
        check_swap_status: fn _id -> {:ok, %{status: :failed, reason: :timeout}} end
      }

      assert {:ok, [failed]} = Swap.check_status("swap_123", failed_sdk)
      assert failed.__struct__ == Breez.Events.SwapFailed
      assert failed.reason == :timeout
    end
  end

  describe "supported_swaps/0" do
    test "returns list of supported swap directions" do
      swaps = Swap.supported_swaps()

      assert {:lightning, :liquid} in swaps
      assert {:liquid, :lightning} in swaps
      assert {:lightning, :onchain} in swaps
      assert {:onchain, :lightning} in swaps
      assert {:liquid, :onchain} in swaps
      assert {:onchain, :liquid} in swaps
    end

    test "does not include same-channel swaps" do
      swaps = Swap.supported_swaps()

      refute {:lightning, :lightning} in swaps
      refute {:liquid, :liquid} in swaps
      refute {:onchain, :onchain} in swaps
    end
  end

  describe "supported?/2" do
    test "returns true for supported directions" do
      assert Swap.supported?(:lightning, :liquid)
      assert Swap.supported?(:liquid, :lightning)
      assert Swap.supported?(:lightning, :onchain)
    end

    test "returns false for unsupported directions" do
      refute Swap.supported?(:lightning, :lightning)
      refute Swap.supported?(:invalid, :lightning)
      refute Swap.supported?(:lightning, :invalid)
    end
  end

  describe "supported_channels/0" do
    test "returns list of supported channels" do
      channels = Swap.supported_channels()

      assert :lightning in channels
      assert :liquid in channels
      assert :onchain in channels
    end
  end

  describe "estimate_fee_percent/2" do
    test "returns fee estimate for lightning-liquid swaps" do
      fee = Swap.estimate_fee_percent(:lightning, :liquid)
      assert %Decimal{} = fee
      assert Decimal.compare(fee, Decimal.new("0")) == :gt
    end

    test "returns higher fee for onchain swaps" do
      ln_liquid_fee = Swap.estimate_fee_percent(:lightning, :liquid)
      onchain_fee = Swap.estimate_fee_percent(:lightning, :onchain)

      assert Decimal.compare(onchain_fee, ln_liquid_fee) in [:gt, :eq]
    end
  end

  describe "SDK configuration" do
    test "returns error when SDK not configured" do
      event = %SwapRequested{
        from_channel: :lightning,
        to_channel: :liquid,
        amount_sats: 100_000,
        timestamp: DateTime.utc_now()
      }

      assert {:error, :sdk_not_configured, []} = Swap.get_quote(event, :unconfigured)
    end
  end
end
