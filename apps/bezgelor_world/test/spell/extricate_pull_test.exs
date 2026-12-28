defmodule BezgelorWorld.Spell.ExtricatePullTest do
  @moduledoc """
  GitHub #2618: the Medic's Extricate (Spell4 42241), "Restore ... health and Pull N party members". Its
  ForcedMove row 95667 (kind 9, a target pulled to the caster) hits the telegraph's targets, but
  `Spell.SupportEffects` moved other units only when hostile to the caster, so no ally was pulled. It pulls
  the Medic's own group, a raid included, or its team in a match, and nobody else.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Group.Manager

  @pos {1000.0, 10.0, 1000.0}

  defp position(zone, guid), do: zone_state(zone).entities[guid].position

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  # A Medic and two others in front of it, each in the telegraph: `mate` is in the Medic's group.
  defp medic_mate_stranger(mate_faction \\ 166) do
    {zone, _world_id} = start_zone()
    base = 9_460_000 + 10 * System.unique_integer([:positive])
    [medic_id, mate_id, stranger_id] = ids = [base, base + 1, base + 2]

    enter = fn id, class, metres, faction ->
      at = if metres == 0.0, do: @pos, else: ahead(@pos, 0.0, metres)

      enter_player(zone, id,
        position: at,
        health: 100_000,
        class: class,
        level: 50,
        faction: faction,
        report: false
      )
    end

    medic = enter.(medic_id, 4, 0.0, 166)
    mate = enter.(mate_id, 1, 10.0, mate_faction)
    stranger = enter.(stranger_id, 1, 8.0, 166)

    Manager.sync()
    {:ok, group} = Manager.form_group([medic_id, mate_id], medic_id)

    on_exit(fn ->
      for cid <- [medic_id, mate_id], do: Manager.leave_group(cid, group)
      for cid <- ids, do: Manager.player_offline(cid)
      Manager.sync()
    end)

    %{zone: zone, medic: medic, mate: mate, stranger: stranger, medic_id: medic_id, group: group}
  end

  defp assert_pulls_only_the_mate(%{zone: zone, medic: medic, mate: mate, stranger: stranger}) do
    assert distance(position(zone, mate), @pos) > 9.0
    before = position(zone, stranger)

    cast(zone, medic, {:spell4, 42_241}, medic, 1)

    eventually(fn -> distance(position(zone, mate), @pos) < 2.0 end, 3_000, "the group member was not pulled in")

    # One cast takes its targets once: the stranger would have moved with the group member.
    assert position(zone, stranger) == before
    assert position(zone, medic) == @pos
  end

  test "Extricate pulls the group member in its telegraph to the Medic, and leaves a stranger where they stand" do
    assert_pulls_only_the_mate(medic_mate_stranger())
  end

  test "Extricate pulls a group member of the other faction" do
    assert_pulls_only_the_mate(medic_mate_stranger(167))
  end

  test "Extricate pulls a member of the Medic's raid" do
    ctx = medic_mate_stranger()
    Manager.request(:set_flags, [ctx.medic_id, ctx.group, BezgelorWorld.Group.Core.flag(:raid)])
    Manager.sync()
    assert Bitwise.band(Manager.state().groups[ctx.group].flags, BezgelorWorld.Group.Core.flag(:raid)) != 0

    assert_pulls_only_the_mate(ctx)
  end

  test "Extricate pulls a teammate in a battleground, where a match makes no group" do
    %{zone: {world_id, instance} = zone, medic: medic, stranger: teammate} = medic_mate_stranger()

    :sys.replace_state(GenServer.whereis(BezgelorWorld.Zone.Instance.via_tuple(world_id, instance)), fn state ->
      Enum.reduce([medic, teammate], state, &put_in(&2.player_info[&1][:pvp_team], 0))
    end)

    cast(zone, medic, {:spell4, 42_241}, medic, 1)
    eventually(fn -> distance(position(zone, teammate), @pos) < 2.0 end, 3_000, "the teammate was not pulled in")
  end
end
