defmodule BezgelorProtocol.PositionSaveTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PositionSave

  @now -576_460_746_000

  test "the interval is 5 s and a session that never saved is due at once" do
    assert PositionSave.interval_ms() == 5_000
    assert PositionSave.due?(%{}, @now)
    assert PositionSave.due?(%{last_position_save: nil}, @now)
  end

  test "due after the interval, not before, on a negative monotonic clock" do
    assert PositionSave.due?(%{last_position_save: @now - 5_000}, @now)
    refute PositionSave.due?(%{last_position_save: @now - 4_999}, @now)
  end

  test "the places login would not resume from are unsafe" do
    for session <- [
          %{taxi_flight: %{}},
          %{carry_flight: %{ms: 10}},
          %{relocating: @now + 1_000},
          %{pending_teleport: %{}},
          %{platform: {77, :lift}},
          %{platform: {77, :other}},
          %{riding: {77, true}},
          %{instance_id: 9},
          %{instance_portal: %{}},
          %{control_guid: 2, entity_guid: 1}
        ] do
      assert PositionSave.unsafe?(session, @now), "expected unsafe: #{inspect(session)}"
    end
  end

  test "an open-world walk is safe, and a past hold is not a hold" do
    refute PositionSave.unsafe?(%{entity_guid: 1, control_guid: 1, instance_id: 1}, @now)
    refute PositionSave.unsafe?(%{relocating: @now - 1}, @now)
    refute PositionSave.unsafe?(%{instance_id: nil}, @now)
  end

  describe "a rider let off in the air" do
    @from {3350.0, -1025.0, -4302.0}
    @ground {3350.0, -1046.0, -4302.0}

    setup do
      # (no character id: nothing is queued)
      {:ok, session: PositionSave.let_off(%{world_id: 51, entity: %{position: @from}}, @from, @ground, @now)}
    end

    test "is stored on the ground below while the fall lasts, then where they are", %{session: session} do
      falling = %{position: {3350.0, -1030.0, -4302.0}}
      assert PositionSave.place(session, falling, @now + 4_999).position == @ground
      assert PositionSave.place(session, falling, @now + 5_000) == falling
      assert PositionSave.place(session, %{position: @from}, @now + 60_000).position == @ground
    end

    test "is stored where they are once in another world, however soon", %{session: session} do
      elsewhere = Map.put(session, :world_id, 22)
      arrived = %{position: {4120.0, -790.0, -2350.0}}
      refute PositionSave.falling?(elsewhere, arrived.position, @now + 1_000)
      assert PositionSave.place(elsewhere, arrived, @now + 1_000) == arrived
    end
  end
end
