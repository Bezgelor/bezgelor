defmodule BezgelorWorld.Combat.MatchPartyTest do
  @moduledoc """
  The Medic's spells for "party members" in a battleground or an arena, in a real zone instance (GitHub #2283,
  #2911). A match puts its teams in no group (`Matching.Manager.match_group/2`), so the zone's party check
  (`Zone.Instance` `same_group?/3`) goes by the team there. Nobody here is in a group unless a test says so.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @empowering 41_533
  @empowering_buff 41_534
  @protection 41_416
  @protection_buff 41_417
  @transfusion_area 77_769
  @transfer 60_902
  @mark_row 210_907
  @empower_row 210_908
  @discharge 38_201

  @medic_id 47_531
  @mate_id 47_532
  @rival_id 47_533
  @stranger_id 47_534

  setup do
    {zone, world_id} = start_zone()

    [medic, mate, rival, stranger] =
      for {id, metres} <- [{@medic_id, 0.0}, {@mate_id, 6.0}, {@rival_id, 4.0}, {@stranger_id, 5.0}] do
        at = if metres == 0.0, do: @pos, else: ahead(@pos, 0.0, metres)
        enter_player(zone, id, class: 4, level: 50, position: at, health: 100_000)
      end

    # Between two rounds: the members of the match can't hurt each other.
    team(zone, %{medic => 0, mate => 0, rival => 1})
    {:ok, zone: zone, world_id: world_id, medic: medic, mate: mate, rival: rival, stranger: stranger}
  end

  test "Empowering Probes buffs the teammate, not the other team nor who is in no match", ctx do
    assert empowered(ctx) == [ctx.medic, ctx.mate]
  end

  test "a group mate on the other team is no party member while the match lasts", ctx do
    group([@medic_id, @rival_id])
    assert empowered(ctx) == [ctx.medic, ctx.mate]
  end

  test "Protection Probes, by the same rule, protects the teammate alone", ctx do
    assert buffed(ctx, @protection, @protection_buff) == [ctx.medic, ctx.mate]
  end

  test "Protection Probes in no match and no group protects the Medic alone", ctx do
    team(ctx.zone, %{ctx.medic => nil, ctx.mate => nil, ctx.rival => nil})
    assert buffed(ctx, @protection, @protection_buff) == [ctx.medic]
  end

  test "without a match the group decides", ctx do
    team(ctx.zone, %{ctx.medic => nil, ctx.mate => nil, ctx.rival => nil})
    group([@medic_id, @rival_id])
    assert empowered(ctx) == [ctx.medic, ctx.rival]
  end

  test "Transfusion goes to the hurt teammate, not to a worse hurt player of the other team", ctx do
    fight(ctx, [ctx.medic, ctx.mate, ctx.rival, ctx.stranger])

    for {guid, percent} <- [{ctx.mate, 50}, {ctx.rival, 20}, {ctx.stranger, 20}],
        do: set_player_health(ctx.zone, guid, div(player(ctx.zone, guid).max_health * percent, 100))

    flush_sent()
    send(zone_pid(ctx.zone), {:spec_auras, ctx.medic, [], [@transfusion_area]})
    assert transfer_targets(2_000) == [ctx.mate]
  end

  test "Critical Priority's mark answers the teammate's Multi-Hit, not the other team's, a group mate or not", ctx do
    %{zone: zone, medic: medic, mate: mate, rival: rival} = ctx
    group([@medic_id, @rival_id])
    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    {:ok, %{spell4IdAugment: augment}} = BezgelorData.Amps.get(718)
    send(zone_pid(zone), {:spec_auras, medic, [], [augment]})
    :ok = Instance.update_entity(zone, medic, &Map.put(&1, :properties, %{154 => 0.0, 29 => 0.0}))
    cast(zone, medic, @discharge, foe, 1)
    eventually(fn -> mark(zone, foe) end)

    # The mark's own count: the Empower it casts could not land on the other team anyway.
    multi_hit(zone, rival, foe)
    assert %{proc: %{fired: 0}} = mark(zone, foe)

    multi_hit(zone, mate, foe)
    assert %{proc: %{fired: 1}} = mark(zone, foe)
    assert eventually(fn -> holders(ctx, &(&1.effect_id == @empower_row)) == [mate] end)
  end

  defp empowered(ctx), do: buffed(ctx, @empowering, @empowering_buff)

  # The units that hold `buff` after one cast of `spell4_id` by the Medic.
  defp buffed(ctx, spell4_id, buff) do
    cast(ctx.zone, ctx.medic, {:spell4, spell4_id}, ctx.medic, 1)
    held = &(&1.spell4_id == buff)
    eventually(fn -> ctx.medic in holders(ctx, held) end)
    # One cast takes its units at once; time for a buff that comes later.
    Process.sleep(500)
    holders(ctx, held)
  end

  # In combat no health regenerates: each player is on the threat list of a foe of its own that does nothing.
  defp fight(ctx, guids) do
    for guid <- guids do
      foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 9.0), health: 10_000_000, level: 50)
      still = %{auto_attack: false, script_flags: %{stationary: true}}
      :ok = Instance.update_creature(ctx.zone, foe, &Map.merge(&1, still))
      :ok = Instance.creature_enter_combat(ctx.zone, foe, guid)
    end

    eventually(fn -> Enum.all?(guids, &MapSet.member?(zone_state(ctx.zone).players_in_combat, &1)) end)
  end

  # The units Transfusion's transfer is cast at within `ms` (ServerSpellStart).
  defp transfer_targets(ms) do
    for {:server_spell_start, data} <- collect(ms), {@transfer, target} <- [spell_start(data)], uniq: true, do: target
  end

  defp spell_start(data) do
    r = PacketReader.new(data)
    {:ok, _cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, _caster, r} = PacketReader.read_uint32(r)
    {:ok, _unknown, r} = PacketReader.read_uint16(r)
    {:ok, target, _r} = PacketReader.read_uint32(r)
    {spell4, target}
  end

  defp holders(ctx, held) do
    info = zone_state(ctx.zone).player_info

    for guid <- [ctx.medic, ctx.mate, ctx.rival, ctx.stranger],
        Enum.any?(Map.values(Map.get(info[guid], :auras) || %{}), held),
        do: guid
  end

  defp mark(zone, foe),
    do: Enum.find(Map.values(Map.get(creature(zone, foe), :auras) || %{}), &(&1.effect_id == @mark_row))

  # A settled Multi-Hit through the zone's impact path: no roll, no cast time.
  defp multi_hit(zone, player, foe) do
    hit = {:dealt_multi_hit, player, foe, %{spell4_id: 29_874, root_spell4_id: 0}}
    send(zone_pid(zone), {:spell_impact, player, foe, [hit], nil})
    zone_state(zone)
  end

  defp team(zone, teams) do
    :sys.replace_state(zone_pid(zone), fn state ->
      Enum.reduce(teams, state, fn {guid, team}, state -> put_in(state.player_info[guid][:pvp_team], team) end)
    end)
  end

  defp group([leader | others] = ids) do
    Groups.sync()
    {:ok, group} = Groups.form_group(ids, leader)

    on_exit(fn ->
      for id <- others ++ [leader], do: Groups.leave_group(id, group)
      Groups.sync()
    end)
  end

  defp zone_pid({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
end
