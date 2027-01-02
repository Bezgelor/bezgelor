defmodule BezgelorWorld.Zone.HeldUnitDeathTest do
  @moduledoc """
  A unit that a script holds in the air (`CreatureCombat.script_pose/4`, `still: true`: in no state) and that dies on its
  way is stopped there in no state too. Stopped in its default state, the client took a data node of "Data Mining" down
  as it burst (`BezgelorWorld.Scripts.DataMining`, #1566).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  # The green data node, and where it starts (WorldLocation2 25654).
  @node 33_272
  @from {2417.5842, -918.4976, -2478.0718}
  @up {2417.5842, -912.4976, -2478.0718}
  @half_way {2417.5842, -915.4976, -2478.0718}
  @minute 60_000

  setup do
    viewer = self()
    on_exit(fn -> CreatureViewers.remove_all(viewer) end)
  end

  test "on its way, it is stopped where it is, in no state" do
    {guid, cs} = posed([{0, @from, ahead(@from)}, {@minute, @up, ahead(@up)}], still: true)
    cs = Creatures.die(cs, guid, @minute |> div(2))

    assert [[{:set_state, 0}, _move_defaults, {:set_position, at}, {:set_rotation, _}]] = told()
    assert_close(at, @half_way)
    assert_close(Creatures.get(cs, guid, @minute).entity.position, @half_way)
  end

  test "standing, it is told nothing about its place" do
    {guid, cs} = posed([{0, @up, ahead(@up)}], still: true)
    Creatures.die(cs, guid, 1_000)

    assert told() == []
    assert_received {:"$gen_cast", {:send_packet, :server_entity_death_state, _}}
  end

  test "one that is not held is stopped in its default state" do
    {guid, cs} = posed([{0, @from, ahead(@from)}, {@minute, @up, ahead(@up)}], [])
    Creatures.die(cs, guid, @minute |> div(2))

    assert [[first | _] = commands] = told()
    refute match?({:set_state, _}, first)
    assert {:set_position, at} = List.keyfind(commands, :set_position, 0)
    assert_close(at, @half_way)
  end

  # A node in the zone, put through the samples at time 0; this process sees it from then on.
  defp posed(samples, opts) do
    spawn = %{creature_id: @node, position: Tuple.to_list(@from), rotation: [0.0, 0.0, 0.0]}
    {1, cs} = Creatures.load_spawns(Creatures.new(51), spawns: [spawn])
    [guid] = Map.keys(cs.creatures)
    cs = update_in(cs.creatures[guid], &CreatureCombat.script_pose(&1, samples, 0, opts))
    CreatureViewers.add(guid, self())
    {guid, cs}
  end

  # The commands of each entity command that came.
  defp told do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, payload}} ->
        [SpellPacketDecode.entity_command(payload).commands | told()]
    after
      0 -> []
    end
  end

  defp ahead({x, y, z}), do: {x, y, z - 1}

  defp assert_close({ax, ay, az}, {bx, by, bz}) do
    assert_in_delta ax, bx, 0.02
    assert_in_delta ay, by, 0.02
    assert_in_delta az, bz, 0.02
  end
end
