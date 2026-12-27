defmodule BezgelorWorld.Tutorial.NpeTurretTest do
  @moduledoc """
  The Sim-Turrets of The Face of the Enemy (10524, Dominion lane; bug report 47:
  "Sim-Turret's don't attack so I can't interrupt"), in the New Player Experience's
  zone instance with the tutorial map script and the turrets' encounter data
  (`new-player-experience.json`, `turret_dominion_lane`):

    * a turret carries Turret Immune (85474, SpellEffectImmunity to Damage): a hit
      shows as immune and takes nothing;
    * it opens fire on a player in range although it is Friendly To All (219): it
      casts Charging (86978, an 8 s cast) at the player;
    * an interrupt from a class ability (the Medic's Paralytic Surge) stops the
      charge and gives its Moment of Opportunity (85472): Turret Immune goes, it is
      Vulnerable and Disabled for 15 s and doesn't charge again meanwhile;
    * then it can be destroyed, and each kill credits objective 21316 (KillCreature
      74862, two); then the Elite Exiles credit 21317 and the quest is done.

  Every packet the player is sent is checked by the client's parser (ScriptCase).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.{Encounter, EncounterSpec}
  alias BezgelorWorld.Scripts.TutorialMap
  alias BezgelorWorld.Spell.Unit

  @turret 74_862
  @charging 86_978
  @turret_immune 85_474
  @moo 85_472
  @elite 73_473
  @quest 10_524
  # The Medic's Paralytic Surge (Spell4 42352: CCStateSet Stun on its telegraph targets)
  # and Discharge.
  @paralytic_surge 26_543
  @discharge 38_201
  # The Spellslinger's Gate (Spell4Base; tier 1 is Spell4 34355).
  @gate 20_325
  @turret_spot {80.83, -864.21, 426.11}

  setup do
    id = 61_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # The chain before it is done; The Face of the Enemy is at the turrets (the mines done).
    for q <- [10_521, 10_532, 10_533], do: MemoryStore.save_quest(id, %{id: q, state: 3, flags: 0, objectives: [], reset: nil})
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 0, objectives: [5, 1, 1, 1, 0, 0], reset: nil})

    zone =
      start_zone(
        world_id: 3460,
        instance_id: 710_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, TutorialMap, nil} | turret_bindings()]
      )

    {:ok, id: id, zone: zone}
  end

  @doc false
  def turret_bindings do
    for {_source, spec} <- EncounterSpec.load_instance_encounters(), spec.creature_id in [73_494, @turret],
        do: {:creature, [spec.creature_id], Encounter, spec}
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp turret_at(zone, at) do
    [c | _] = eventually(fn -> match?([_ | _], l = creatures_of(zone, @turret, at, 3.0)) && l end, 2_000) || flunk("no turret at #{inspect(at)}")
    c.entity.guid
  end

  defp creature(zone, guid), do: Instance.get_creature(zone, guid)

  # Stand `d` units from the unit at `target`, facing it (along +x from it).
  defp face(zone, guid, {x, y, z} = target, d) do
    me = {x + d, y, z}
    Instance.player_moved(zone, guid, me, {Telegraph.angle_to(me, target), 0.0, 0.0})
    _ = Instance.info(zone)
  end

  defp cast(zone, guid, base, target, n),
    do: Instance.cast_spell(zone, guid, %{spell4_base_id: base, target_id: target, client_cast_id: n})

  # The bar's ClientCastSpellContinuous: no client cast id, nothing to confirm (CastSpellHandler).
  defp cast_from_bar(zone, guid, base, target),
    do: Instance.cast_spell(zone, guid, %{spell4_base_id: base, tier: 1, target_id: target, client_cast_id: 0, confirm_cast: false})

  # The ServerSpellStart casts in a list of packets, as {caster, spell4_id}.
  defp spell_starts(packets) do
    for {:server_spell_start, payload} <- packets do
      r = PacketReader.new(payload)
      {:ok, _cast_id, r} = PacketReader.read_uint32(r)
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, _root, r} = PacketReader.read_bits(r, 18)
      {:ok, _parent, r} = PacketReader.read_bits(r, 18)
      {:ok, caster, _} = PacketReader.read_uint32(r)
      {caster, spell4_id}
    end
  end

  defp log_type(payload) do
    {:ok, type, _} = payload |> PacketReader.new() |> PacketReader.read_bits(6)
    type
  end

  test "a turret fires at the player, an interrupt opens it up, destroying both credits 21316, then 21317",
       %{id: id, zone: zone} do
    medic = [faction_id: 166, race: 12, class: 4, level: 2]
    far = {150.0, -855.0, 470.0}
    guid = enter(zone, connection(), id: id, position: far, character: medic, luck: false)
    # A zone gives a level 2 Medic 400 health whatever the entry says, and one charge takes more.
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
    turret = turret_at(zone, @turret_spot)

    # Turret Immune from the start (a passive of its encounter).
    assert eventually(fn -> MapSet.member?(Unit.from_creature(creature(zone, turret)).effect_immunities, 8) end, 2_000)
    assert creature(zone, turret).ai.state == :idle

    # In range it opens fire although it is Friendly To All: Charging, at the player.
    collect_packets(0)
    face(zone, guid, @turret_spot, 6.0)
    assert eventually(fn -> creature(zone, turret).ai.state == :combat end, 3_000), "the turret never aggroed"
    packets = collect_packets_for(2_500)
    assert {turret, @charging} in spell_starts(packets), "no Charging: #{inspect(spell_starts(packets))}"

    # While immune, a hit shows as immune and takes nothing.
    health = creature(zone, turret).entity.health
    cast(zone, guid, @discharge, turret, 1)
    logs = for {:server_combat_log, data} <- collect_packets_for(1_500), do: log_type(data)
    assert 18 in logs, "no CombatLogImmune: #{inspect(logs)}"
    assert creature(zone, turret).entity.health == health

    # The interrupt: Paralytic Surge stuns it mid-charge. Its Moment of Opportunity
    # removes Turret Immune and leaves it Vulnerable (9) and Disabled (12).
    assert eventually(fn -> (c = creature(zone, turret)) && is_integer(c[:casting_until]) && c.casting_until > now() end, 10_000)
    face(zone, guid, @turret_spot, 6.0)
    cast(zone, guid, @paralytic_surge, turret, 2)

    unit = eventually(fn -> (u = Unit.from_creature(creature(zone, turret))) && @moo in u.auras && u end, 3_000)
    assert unit, "no Moment of Opportunity: #{inspect(Unit.from_creature(creature(zone, turret)).auras)}"
    assert eventually(fn -> not (@turret_immune in Unit.from_creature(creature(zone, turret)).auras) end, 1_000)
    assert 9 in Unit.from_creature(creature(zone, turret)).cc_states
    assert 12 in Unit.from_creature(creature(zone, turret)).cc_states

    # Disabled: no new charge while the window lasts.
    packets = collect_packets_for(2_000)
    refute {turret, @charging} in spell_starts(packets)

    # Destroyed in the window: objective 21316 (index 4) counts it.
    strike_down(zone, guid, turret)
    assert eventually(fn -> Enum.at(quest(id).objectives, 4) == 1 end, 2_000), "21316: #{inspect(quest(id))}"

    # The second turret the same way, once Paralytic Surge is off its 25 s cooldown.
    other_spot = {114.16, -864.21, 428.63}
    other = turret_at(zone, other_spot)
    face(zone, guid, other_spot, 6.0)

    assert eventually(
             fn ->
               if (c = creature(zone, other)) && is_integer(c[:casting_until]) && c.casting_until > now(),
                 do: cast(zone, guid, @paralytic_surge, other, 3)

               Process.sleep(500)
               @moo in Unit.from_creature(creature(zone, other)).auras
             end,
             35_000
           ),
           "the second turret was never interrupted"

    strike_down(zone, guid, other)
    assert eventually(fn -> Enum.at(quest(id).objectives, 4) == 2 end, 2_000), "21316: #{inspect(quest(id))}"

    # 21317: the three Virtual Elite Exiles (Faction 171), then the quest is done.
    for c <- creatures_of(zone, @elite, {147.0, -855.0, 500.0}, 80.0) |> Enum.take(3) do
      strike_down(zone, guid, c.entity.guid)
    end

    assert eventually(fn -> quest(id).state in [2, 3] end, 3_000), "10524: #{inspect(quest(id))}"
  end

  test "an interrupted turret is immune again when its Moment of Opportunity is over", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: {150.0, -855.0, 470.0}, character: [faction_id: 166, race: 12, class: 4, level: 2], health: 100_000)
    turret = turret_at(zone, @turret_spot)
    face(zone, guid, @turret_spot, 6.0)
    assert eventually(fn -> (c = creature(zone, turret)) && is_integer(c[:casting_until]) && c.casting_until > now() end, 10_000)
    cast(zone, guid, @paralytic_surge, turret, 1)
    assert eventually(fn -> not (@turret_immune in Unit.from_creature(creature(zone, turret)).auras) end, 3_000)

    # 15 s later (the Proxy's delay) Turret Immune is back, and it charges again.
    assert eventually(fn -> @turret_immune in Unit.from_creature(creature(zone, turret)).auras end, 17_000)
    assert eventually(fn -> (c = creature(zone, turret)) && is_integer(c[:casting_until]) && c.casting_until > now() end, 12_000)
  end

  test "a level 1 Medic interrupts from the bar (aimed at itself) and then destroys the turret", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: {150.0, -855.0, 470.0}, character: [faction_id: 166, race: 12, class: 4, level: 1], health: 100_000, luck: false)
    turret = turret_at(zone, @turret_spot)
    face(zone, guid, @turret_spot, 6.0)
    assert eventually(fn -> (c = creature(zone, turret)) && is_integer(c[:casting_until]) && c.casting_until > now() end, 10_000)

    # The client's bar sends Paralytic Surge with the player itself as the target; the turret is hit by the telegraph.
    collect_packets(0)
    face(zone, guid, @turret_spot, 6.0)
    cast_from_bar(zone, guid, @paralytic_surge, guid)

    unit = eventually(fn -> (u = Unit.from_creature(creature(zone, turret))) && @moo in u.auras && u end, 3_000)
    assert unit, "no Moment of Opportunity: #{inspect(Unit.from_creature(creature(zone, turret)).auras)}"
    assert eventually(fn -> not (@turret_immune in Unit.from_creature(creature(zone, turret)).auras) end, 1_000)

    # Discharge from the bar with the player itself as the target (as the log shows): it still lands.
    health = creature(zone, turret).entity.health
    face(zone, guid, @turret_spot, 6.0)
    cast_from_bar(zone, guid, @discharge, guid)
    assert eventually(fn -> creature(zone, turret).entity.health < health end, 3_000)
  end

  @tag timeout: 180_000
  test "a turret interrupted a second time opens up again", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: {150.0, -855.0, 470.0}, character: [faction_id: 166, race: 12, class: 4, level: 1], health: 100_000, luck: false)
    turret = turret_at(zone, @turret_spot)

    interrupt = fn n ->
      assert eventually(
               fn ->
                 face(zone, guid, @turret_spot, 6.0)
                 :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})

                 if (c = creature(zone, turret)) && is_integer(c[:casting_until]) && c.casting_until > now(),
                   do: cast_from_bar(zone, guid, @paralytic_surge, guid)

                 Process.sleep(300)
                 @moo in Unit.from_creature(creature(zone, turret)).auras
               end,
               40_000
             ),
             "interrupt #{n}: no Moment of Opportunity: #{inspect(Unit.from_creature(creature(zone, turret)).auras)}"

      assert eventually(fn -> not (@turret_immune in Unit.from_creature(creature(zone, turret)).auras) end, 1_000)
      assert 9 in Unit.from_creature(creature(zone, turret)).cc_states
    end

    interrupt.(1)
    assert eventually(fn -> @turret_immune in Unit.from_creature(creature(zone, turret)).auras end, 17_000)
    interrupt.(2)

    # Disabled for the window: no charge starts in the next 13 s.
    refute eventually(fn -> (c = creature(zone, turret)) && is_integer(c[:casting_until]) && c.casting_until > now() end, 13_000)
  end

  # Bug report 54 (bez-27u), as the dev log has it: a level 1 Medic casting from the bar interrupts
  # the first turret and kills it with Discharge; about 25 s later the second turret is interrupted
  # from 8.9 m (the report's position) and hit with Discharge 0.8 s later. Live, the second one kept
  # Turret Immune and took nothing.
  @tag timeout: 180_000
  test "the second turret, interrupted after the first is destroyed, opens up and takes damage", %{id: id, zone: zone} do
    medic = [faction_id: 166, race: 12, class: 4, level: 1]
    guid = enter(zone, connection(), id: id, position: {150.0, -855.0, 470.0}, character: medic, health: 100_000, luck: false)
    first = turret_at(zone, @turret_spot)
    other_spot = {114.16, -864.21, 428.63}
    other = turret_at(zone, other_spot)

    # Between the two (6 m from the first, 27 m from the second): both open fire.
    face(zone, guid, @turret_spot, 6.0)
    charging? = fn t -> (c = creature(zone, t)) && is_integer(c[:casting_until]) && c.casting_until > now() end
    assert eventually(fn -> charging?.(first) end, 10_000)
    cast_from_bar(zone, guid, @paralytic_surge, guid)
    first_at = now()
    assert eventually(fn -> @moo in Unit.from_creature(creature(zone, first)).auras end, 3_000)

    # Discharge from the bar 1.2 s later lands; then it is destroyed.
    Process.sleep(1_200)
    health = creature(zone, first).entity.health
    cast_from_bar(zone, guid, @discharge, guid)
    assert eventually(fn -> creature(zone, first).entity.health < health end, 3_000), "no damage on the first turret"
    strike_down(zone, guid, first)
    assert eventually(fn -> Enum.at(quest(id).objectives, 4) == 1 end, 2_000)

    # The report's spot, 8.9 m from the second turret (on its -x side), facing it.
    me = {105.4, -864.2, 427.2}
    Instance.player_moved(zone, guid, me, {Telegraph.angle_to(me, other_spot), 0.0, 0.0})

    # About 25 s after the first interrupt (Paralytic Surge is off its cooldown), mid-charge.
    Process.sleep(max(25_000 - (now() - first_at), 0))

    assert eventually(
             fn ->
               :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
               if charging?.(other), do: cast_from_bar(zone, guid, @paralytic_surge, guid)
               Process.sleep(300)
               @moo in Unit.from_creature(creature(zone, other)).auras
             end,
             30_000
           ),
           "the second turret: no Moment of Opportunity: #{inspect(Unit.from_creature(creature(zone, other)).auras)}"

    unit = Unit.from_creature(creature(zone, other))
    refute @turret_immune in unit.auras, "the second turret kept Turret Immune: #{inspect(unit.auras)}"
    refute MapSet.member?(unit.effect_immunities, 8)

    # Discharge from the bar 0.8 s later, from 8.9 m: it lands.
    Process.sleep(500)
    health = creature(zone, other).entity.health
    cast_from_bar(zone, guid, @discharge, guid)
    assert eventually(fn -> creature(zone, other).entity.health < health end, 3_000), "no damage on the second turret"
  end

  # bez-h1e7: a Spellslinger's interrupt is Gate (34355: "Blink forward 20m and apply a Stun"),
  # whose Stun (Proxy 30436 at 140 ms, a 4 by 19 m rectangle ahead) lands along the path before
  # the blink (ForcedMove at 200 ms). The blink used to happen at 140 ms, so the stun was placed
  # at the landing point, past the turret, and no Spellslinger standing in front of one could
  # open it up; from 28 m (beyond the path) it did.
  for d <- [2.5, 12.0] do
    @d d
    test "a level 1 Spellslinger's Gate from #{d} m stuns the turret on its path before the blink", %{id: id, zone: zone} do
      slinger = [faction_id: 166, race: 1, class: 7, level: 1]
      guid = enter(zone, connection(), id: id, position: {150.0, -855.0, 470.0}, character: slinger, health: 100_000, luck: false)
      turret = turret_at(zone, @turret_spot)
      face(zone, guid, @turret_spot, @d)
      assert eventually(fn -> (c = creature(zone, turret)) && is_integer(c[:casting_until]) && c.casting_until > now() end, 10_000)

      face(zone, guid, @turret_spot, @d)
      cast(zone, guid, @gate, turret, 1)

      unit = eventually(fn -> (u = Unit.from_creature(creature(zone, turret))) && @moo in u.auras && u end, 3_000)
      assert unit, "no Moment of Opportunity: #{inspect(Unit.from_creature(creature(zone, turret)).auras)}"

      # And it blinked its 20 m, through the turret.
      {x, _, _} = @turret_spot
      landed? = fn -> match?({:ok, %{position: {px, _, _}}} when abs(px - (x + @d - 20.0)) < 0.5, Instance.get_entity(zone, guid)) end
      assert eventually(landed?, 1_000), "not blinked: #{inspect(Instance.get_entity(zone, guid))}"
    end
  end

  # A player at `d` units from the turret (along +x), in view, not interacting with it.
  test "a turret fires at a player within its 30 m line and not at one beyond", %{id: id, zone: zone} do
    near = {80.83 + 25.0, -864.21, 426.11}
    guid = enter(zone, connection(), id: id, position: near, character: [faction_id: 166, race: 12, class: 4, level: 1], health: 100_000, luck: false)
    turret = turret_at(zone, @turret_spot)
    assert eventually(fn -> creature(zone, turret).ai.state == :combat end, 4_000), "no fire at 25 m"

    # Out to 40 m: it lets go, does not move, and stays immune.
    Instance.player_moved(zone, guid, {80.83 + 40.0, -864.21, 426.11}, {0.0, 0.0, 0.0})
    assert eventually(fn -> creature(zone, turret).ai.state == :idle end, 3_000), "still in combat at 40 m"
    assert creature(zone, turret).entity.position == @turret_spot
    assert @turret_immune in Unit.from_creature(creature(zone, turret)).auras
    refute eventually(fn -> creature(zone, turret).ai.state == :combat end, 3_000)
  end

  test "a player who walks away mid-charge is not hit and the turret leaves combat", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: {80.83 + 20.0, -864.21, 426.11}, character: [faction_id: 166, race: 12, class: 4, level: 1], health: 100_000, luck: false)
    turret = turret_at(zone, @turret_spot)
    assert eventually(fn -> (c = creature(zone, turret)) && is_integer(c[:casting_until]) && c.casting_until > now() end, 6_000)
    collect_packets(0)
    {:ok, %{health: before}} = Instance.get_entity(zone, guid)
    Instance.player_moved(zone, guid, {80.83 + 60.0, -864.21, 426.11}, {0.0, 0.0, 0.0})
    assert eventually(fn -> creature(zone, turret).ai.state == :idle end, 3_000)
    Process.sleep(9_000)
    packets = collect_packets(0)
    assert :server_spell_finish in Enum.map(packets, &elem(&1, 0)), "the cast bar was not stopped"
    assert {:ok, %{health: ^before}} = Instance.get_entity(zone, guid)
  end

  defp now, do: System.monotonic_time(:millisecond)

  # Hit it with the Medic's Discharge until it dies (the real damage path), lowering
  # its health so that a hit or two is enough, standing in front of it where it is now.
  defp strike_down(zone, guid, target) do
    dead? = fn ->
      case creature(zone, target) do
        %{entity: %{health: h}} -> h <= 0
        _ -> true
      end
    end

    killed =
      Enum.reduce_while(1..10, false, fn n, _ ->
        :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
        :ok = Instance.update_creature(zone, target, fn c -> %{c | entity: %{c.entity | health: min(c.entity.health, 1)}} end)
        at = BezgelorWorld.Zone.CreatureCombat.current_position(creature(zone, target), now())
        face(zone, guid, at, 2.0)
        cast(zone, guid, @discharge, target, 100 + n)
        if eventually(dead?, 1_500), do: {:halt, true}, else: {:cont, false}
      end)

    assert killed, "ten casts did not kill #{inspect(creature(zone, target) && creature(zone, target).entity)}"
  end
end
