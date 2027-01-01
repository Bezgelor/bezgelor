defmodule BezgelorWorld.Zone.BurningblueDawngrazerTest do
  @moduledoc """
  "Something Old, New, Eldan, and Blue" (5546, Whitevale, GitHub #2709): the Burningblue Dawngrazer (24372) stood beside
  the Whitevale Eldan Pylon (24371) before the pylon was used. The datacube there (25843) says the device makes such
  creatures, and its step (8321, index 4) follows the pylon's (8320, index 3).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @quest 5546
  @dawngrazer 24_372
  # WorldLocation2 17945, the marker of 8321, 23 m from the pylon.
  @marker {4104.84, -914.04, -978.42}

  @pylon 24_371
  @pylon_at {4082.5, -915.5, -972.5}
  # The pylon's activate spell, an interaction ("Metronome CSI").
  @pylon_window 30_814

  # A player at the pylon at this point of the quest (nil: not on it).
  defp at_the_pylon(objectives) do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if objectives,
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: @pylon_at,
        character: [level: 28, faction_id: 167],
        health: 100_000
      )

    {zone, guid}
  end

  defp shown?({zone, guid}) do
    assert [dawngrazer] = creatures_of(zone, @dawngrazer, @marker, 5.0)
    not MapSet.member?(Instance.hidden_units(zone, guid), dawngrazer.entity.guid)
  end

  test "it is not there without the quest" do
    refute shown?(at_the_pylon(nil))
  end

  test "using the pylon brings it" do
    {zone, guid} = player = at_the_pylon([1, 1, 1, 0, 0, 0])
    refute shown?(player)

    assert [pylon] = creatures_of(zone, @pylon, @pylon_at, 5.0)
    Instance.activate_unit(zone, guid, pylon.entity.guid)
    cast_id = pylon_cast()

    # The window opened, and the interaction won.
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)

    assert eventually(fn -> shown?(player) end, 5_000)
  end

  test "it stays for the step after its own, so that it does not vanish as it dies" do
    assert shown?(at_the_pylon([1, 1, 1, 1, 1, 0]))
  end

  test "it is gone when the quest's steps are done" do
    refute shown?(at_the_pylon([1, 1, 1, 1, 1, 1]))
  end

  # The cast of the pylon's window (creatures nearby may cast too).
  defp pylon_cast do
    assert_receive {:sent, :server_spell_start, start, _}, 3_000
    {:ok, cast_id, reader} = start |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
    if spell4_id == @pylon_window, do: cast_id, else: pylon_cast()
  end
end
