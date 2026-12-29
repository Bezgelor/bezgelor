defmodule BezgelorWorld.Combat.ScenariosTest do
  @moduledoc """
  Combat scenarios in a real zone instance (real timers, the spell pipeline
  and creature AI), each ending with the zone's combat state checked for
  consistency (`CombatCase.assert_consistent/1`) and every packet sent
  checked by the client's parser:

    * crowd control on a chasing creature;
    * leash mid-cast; the target dying mid-cast; the caster dying mid-cast;
    * casting while moving (cast times interrupted, instants not);
    * a cone's range edge;
    * several attackers, threat order and a taunt;
    * a class pet's damage counting for its owner;
    * stealth against aggro;
    * a duel with a creature joining in.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Auras, Unit}
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}

  # Spell4Base ids from the classes' level 1-15 kits.
  @kick 38017
  @plasma_blast 18569
  @telekinetic_strike 19102
  @mind_burst 19019
  @incapacitate 19355
  @artillery_bot 27002
  @bruiser_bot 27082
  # Stealth - Stalker - Base - Offensive - Activate (Spell4).
  @stealth 46073
  # [Brawler] Yeti - Melee Charged Attack: a 3 s creature cast (Spell4).
  @charged_attack 3943

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp conn(zone, guid), do: zone_state(zone).player_info[guid].connection

  # {cast id, spell4} of a ServerSpellStart; {cast id, result} of a ServerSpellInterrupted1.
  defp spell_start(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    {id, spell4}
  end

  defp interrupted(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_uint32(r)
    {:ok, result, _} = PacketReader.read_bits(r, 9)
    {id, result}
  end

  defp first_cast(packets) do
    Enum.find_value(packets, fn
      {:server_spell_start, data} -> elem(spell_start(data), 0)
      _ -> nil
    end)
  end

  # -- crowd control on a moving creature --------------------------------------------

  test "crowd control stops a chasing creature where it stands; it chases again after", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 1, class: 3, level: 15, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 20.0), health: 100_000)
    view(creature, conn(ctx.zone, player))

    Instance.creature_enter_combat(ctx.zone, creature, player)
    # It runs at us.
    eventually(fn -> Map.get(creature(ctx.zone, creature), :move) != nil end, 3_000, "never chased")

    # Incapacitate (Subdue, 4 s) lands on it mid-run.
    cast(ctx.zone, player, @incapacitate, creature)
    eventually(fn -> 24 in Auras.cc_states(Map.get(creature(ctx.zone, creature), :auras, %{})) end, 2_000)

    c1 = creature(ctx.zone, creature)
    assert Map.get(c1, :move) == nil
    p1 = CreatureCombat.current_position(c1, now())
    Process.sleep(1_000)
    p2 = CreatureCombat.current_position(creature(ctx.zone, creature), now())
    assert p1 == p2, "a subdued creature moved from #{inspect(p1)} to #{inspect(p2)}"

    # When it ends the creature comes on again.
    eventually(fn -> 24 not in Auras.cc_states(Map.get(creature(ctx.zone, creature), :auras, %{})) end, 5_000)

    eventually(
      fn ->
        c = creature(ctx.zone, creature)
        Map.get(c, :move) != nil or CreatureCombat.current_position(c, now()) != p2
      end,
      3_000,
      "never chased again"
    )

    assert_consistent(ctx.zone)
  end

  # -- mid-cast ------------------------------------------------------------------------

  test "leash mid-cast: a creature that evades while casting doesn't land the cast", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 2, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 3.0), health: 100_000)
    view(creature, conn(ctx.zone, player))
    :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :attack_override, @charged_attack))
    Instance.creature_enter_combat(ctx.zone, creature, player)

    eventually(
      fn -> Enum.any?(collect(100, 2), &match?({:server_spell_start, _}, &1)) end,
      5_000,
      "the creature never started its charged attack"
    )

    # It has chased us 45 units from where the fight began: past its leash,
    # it gives up during its 3 s cast.
    :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :leash_position, ahead(@pos, yaw, 48.0)))
    eventually(fn -> creature(ctx.zone, creature).ai.state == :evade end, 3_000)
    health = player(ctx.zone, player).health
    Process.sleep(3_200)
    assert player(ctx.zone, player).health == health, "an evading creature's cast landed"
    assert map_size(zone_state(ctx.zone).creature_casters[creature].pending) == 0
    assert_consistent(ctx.zone)
  end

  test "the target dies mid-cast: the cast completes, hits nothing, no crash", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 3, class: 3, level: 15, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 10.0), health: 10_000)

    flush_sent()
    cast(ctx.zone, player, @telekinetic_strike, creature)
    cast_id = eventually(fn -> first_cast(collect(100, 3)) end, 2_000)

    # Someone else kills it during the 1.25 s cast.
    Instance.damage_creature(ctx.zone, creature, 0, 10_000)
    assert creature(ctx.zone, creature).ai.state == :dead

    packets = collect(2_000, 3)
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1)) or
             Enum.any?(packets, fn
               {:server_spell_interrupted1, d} -> elem(interrupted(d), 0) == cast_id
               _ -> false
             end)

    assert creature(ctx.zone, creature).entity.health == 0
    assert_consistent(ctx.zone)
  end

  test "the caster dies mid-cast: the cast is cancelled and nothing fires after the wake-up", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 4, class: 7, level: 15, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 3.0), health: 1_000_000, level: 15)
    view(creature, conn(ctx.zone, player))
    Instance.creature_enter_combat(ctx.zone, creature, player)
    # Its first swing: from now on it swings every 2.5 s.
    eventually(fn -> player(ctx.zone, player).health < 1_000_000 end, 6_000, "never hit")

    # Gather Focus: a 3 s cast. At 1 health the next swing (within 2.5 s) kills.
    flush_sent()
    cast(ctx.zone, player, {:spell4, 39330}, 0, 9)

    cast_id =
      eventually(
        fn ->
          Enum.find_value(collect(100, 4), fn
            {:server_spell_start, data} -> (s = spell_start(data)) && elem(s, 1) == 39330 && elem(s, 0)
            _ -> nil
          end)
        end,
        2_000,
        "Gather Focus never started"
      )
    set_player_health(ctx.zone, player, 1)

    packets = eventually(fn ->
      p = collect(200, 4)
      if Enum.any?(p, &match?({:server_entity_death_state, _}, &1)), do: p
    end, 4_000, "the player never died")

    rest = packets ++ collect(3_500, 4)

    cancelled =
      for {:server_spell_interrupted1, d} <- rest, {id, result} = interrupted(d), id == cast_id, do: result

    assert cancelled == [0x39], "cast #{cast_id} not cancelled for a dead caster: #{inspect(cancelled)}"
    # Gather Focus (a lasting buff) never landed.
    refute Enum.any?(Map.values(zone_state(ctx.zone).player_info[player].auras), &(&1.spell4_id == 39330)),
           "the dead caster's cast went off"

    state = assert_consistent(ctx.zone)
    assert state.player_info[player].ghost != nil
    assert state.player_info[player].caster.pending == %{}

    # Wake up: alive, no stray cast.
    Instance.resurrect(ctx.zone, player, 1)
    eventually(fn -> player(ctx.zone, player).health > 0 end)
    Process.sleep(3_200)
    refute Enum.any?(Map.values(zone_state(ctx.zone).player_info[player].auras), &(&1.spell4_id == 39330)),
           "the cast went off after the wake-up"

    assert_consistent(ctx.zone)
  end

  test "a dead player whose ghost couldn't be built leaves without taking the zone down", ctx do
    player = enter_player(ctx.zone, 16, position: @pos, health: 1_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 15)
    Instance.creature_enter_combat(ctx.zone, creature, player)
    eventually(fn -> player(ctx.zone, player).health < 1_000 end, 6_000, "never hit")
    set_player_health(ctx.zone, player, 1)
    eventually(fn -> zone_state(ctx.zone).player_info[player].ghost != nil end, 6_000, "never died")

    # The ghost's create packet failed (e.g. the database was unreachable).
    {world, instance} = ctx.zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    :sys.replace_state(pid, fn s -> put_in(s.player_info[player].ghost.guid, nil) end)

    assert {:ok, _entity} = Instance.leave(ctx.zone, player)
    assert Process.alive?(pid)
    # (creatures drop a departed player from their threat on their next tick)
    Process.sleep(400)
    assert_consistent(ctx.zone)
  end

  # -- casting while moving -----------------------------------------------------------

  # bez-i8x (the owner's decision): movement cancels only a Stationary cast (propertyFlags
  # 0x200). Telekinetic Strike (19102, 1.25 s, the Esper's first ability) has none: the
  # client's tooltip calls it "Mobile", and it goes on while the Esper moves.
  test "a Mobile cast-time ability goes on through a 5 m move and fires, as an instant does", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 5, class: 3, level: 15, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 10.0), health: 1_000_000)

    flush_sent()
    cast(ctx.zone, player, @telekinetic_strike, creature)
    cast_id = eventually(fn -> first_cast(collect(100, 5)) end, 2_000)
    pending = zone_state(ctx.zone).player_info[player].caster.pending[cast_id]
    refute BezgelorWorld.Spell.CastMethod.moving_interrupted?(pending.spell4)

    # A 5 m move mid-cast, after the first second, before the 1.25 s cast ends.
    Process.sleep(max(pending.started_at + 1_050 - System.monotonic_time(:millisecond), 0))
    move(ctx.zone, player, ahead(@pos, yaw, 2.5), yaw)
    move(ctx.zone, player, ahead(@pos, yaw, 5.0), yaw)

    packets = collect(1_500, 5)
    refute Enum.any?(packets, &match?({:server_spell_interrupted1, _}, &1))
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    move(ctx.zone, player, @pos, yaw)

    # Turning on the spot (rotation only) doesn't interrupt.
    Process.sleep(1_300)
    flush_sent()
    cast(ctx.zone, player, @telekinetic_strike, creature, 2)
    eventually(fn -> first_cast(collect(100, 5)) end, 2_000)
    move(ctx.zone, player, ahead(@pos, yaw, 3.0), yaw + 0.5)
    packets = collect(1_800, 5)
    refute Enum.any?(packets, &match?({:server_spell_interrupted1, _}, &1))
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))

    # Mind Burst is instant (it spends Psi Points): moving right after doesn't stop it.
    Instance.change_vital(ctx.zone, player, 6, 5)
    Process.sleep(1_300)
    flush_sent()
    cast(ctx.zone, player, @mind_burst, creature, 3)
    move(ctx.zone, player, ahead(@pos, yaw, 6.0), yaw)
    packets = collect(1_500, 5)
    refute Enum.any?(packets, &match?({:server_spell_interrupted1, _}, &1))
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert_consistent(ctx.zone)
  end

  # -- telegraph edges ------------------------------------------------------------------

  test "a cone hits a creature whose edge is just inside its radius and misses one just outside", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 6, position: @pos, yaw: yaw, health: 1_000_000)
    inside = spawn_creature(ctx.world_id, ahead(@pos, yaw, 1.0), health: 100_000)
    hit_radius = Unit.from_creature(creature(ctx.zone, inside)).hit_radius

    # Kick's cone (TelegraphDamage 168): radius 7, which reaches out by the caster's half hit radius
    # (NexusForever Telegraph.casterHitRadius; a player's is 1.0); a unit counts with half its own.
    caster_hit_radius = 1.0
    edge = 7.0 + caster_hit_radius / 2 + hit_radius / 2
    :ok = Instance.update_creature(ctx.zone, inside, &put_in(&1.entity.position, ahead(@pos, yaw, edge - 0.05)))
    outside = spawn_creature(ctx.world_id, ahead(@pos, yaw + 0.3, edge + 0.3), health: 100_000)

    cast(ctx.zone, player, @kick, 0)
    eventually(fn -> creature(ctx.zone, inside).entity.health < 100_000 end, 2_000, "the edge-inside creature wasn't hit")
    Process.sleep(300)
    assert creature(ctx.zone, outside).entity.health == 100_000, "the creature beyond the edge was hit"
    assert_consistent(ctx.zone)
  end

  # -- several attackers, threat, taunt -------------------------------------------------

  test "threat: the top attacker is the target; a taunt takes it for its duration; both get credit", ctx do
    yaw = 0.0
    a = enter_player(ctx.zone, 7, level: 15, position: @pos, yaw: yaw, health: 1_000_000)
    spot = ahead(@pos, yaw, 4.0)
    b_pos = ahead(spot, yaw, 4.0)
    b = enter_player(ctx.zone, 8, level: 15, position: b_pos, yaw: yaw + :math.pi(), health: 1_000_000)
    creature = spawn_creature(ctx.world_id, spot, health: 1_000_000, level: 15)

    # A hits twice (Kick and a punch); B once, later.
    cast(ctx.zone, a, @kick, creature)
    eventually(fn -> creature(ctx.zone, creature).ai.target_guid == a end, 3_000)
    Instance.set_target(ctx.zone, b, creature)
    Process.sleep(1_100)
    Instance.default_attack(ctx.zone, b)
    eventually(fn -> Map.has_key?(creature(ctx.zone, creature).ai.threat_table, b) end, 3_000)

    c = creature(ctx.zone, creature)
    assert c.ai.threat_table[a] > c.ai.threat_table[b]
    assert c.ai.target_guid == a

    # B taunts (Plasma Blast: Taunt, 5 s): the creature turns on B despite A's threat.
    # The blast itself damages the creature, so B gains the threat of that damage; how
    # that compares with A's lead depends on the damage rolls and on timing under load.
    # What a taunt must not do is move the threat values, so give A a lead no blast can
    # close and check that A's value is untouched and B's grew only by the blast's damage.
    :ok =
      Instance.update_creature(ctx.zone, creature, fn c ->
        put_in(c.ai.threat_table[a], c.ai.threat_table[a] + 1_000_000)
      end)

    before = creature(ctx.zone, creature)
    Process.sleep(1_100)
    cast(ctx.zone, b, @plasma_blast, creature, 2)
    eventually(fn -> creature(ctx.zone, creature).ai.target_guid == b end, 3_000, "the taunt didn't take")
    c = creature(ctx.zone, creature)
    assert c.ai.threat_table[a] == before.ai.threat_table[a], "a taunt shouldn't change A's threat"
    assert c.ai.threat_table[a] > c.ai.threat_table[b], "a taunt shouldn't change threat order"

    b_gain = c.ai.threat_table[b] - before.ai.threat_table[b]
    damage = before.entity.health - c.entity.health
    assert b_gain >= 0
    assert b_gain <= damage * 3, "B gained #{b_gain} threat from #{damage} damage: the taunt added threat"

    # After it, back to the top of the list.
    eventually(fn -> creature(ctx.zone, creature).ai.target_guid == a end, 8_000, "never went back to A")

    participants = creature(ctx.zone, creature).ai.combat_participants
    assert a in participants and b in participants
    assert_consistent(ctx.zone)
  end

  # -- pets ------------------------------------------------------------------------------

  test "an Engineer's Artillerybot attacks its owner's target; its damage is the owner's threat", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 9, class: 2, level: 15, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 8.0), health: 1_000_000)

    cast(ctx.zone, player, @artillery_bot)

    pet =
      eventually(
        fn ->
          zone_state(ctx.zone).zone_creatures.creatures
          |> Enum.find_value(fn {guid, c} -> if get_in(c, [:spawn_def, :pet, :owner]) == player, do: guid end)
        end,
        3_000,
        "no pet"
      )

    # A bot on Assist joins in once its owner's target fights the owner (#3551).
    {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, creature, player, 1)
    own = creature(ctx.zone, creature).ai.threat_table[player]
    Instance.set_target(ctx.zone, player, creature)

    eventually(fn -> creature(ctx.zone, creature).entity.health < 999_999 end, 10_000, "the pet never attacked")
    threat = creature(ctx.zone, creature).ai.threat_table
    assert threat[player] > own, "the pet's damage isn't its owner's threat: #{inspect(threat)}"
    refute Map.has_key?(threat, pet)
    assert_consistent(ctx.zone)
  end

  test "an Engineer's Bruiser Bot crushes its owner's target (a channel proxying its hit)", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 13, class: 2, level: 15, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 8.0), health: 1_000_000)

    cast(ctx.zone, player, @bruiser_bot)

    eventually(
      fn ->
        Enum.any?(zone_state(ctx.zone).zone_creatures.creatures, fn {_g, c} ->
          get_in(c, [:spawn_def, :pet, :owner]) == player
        end)
      end,
      3_000,
      "no pet"
    )

    {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, creature, player, 1)
    own = creature(ctx.zone, creature).ai.threat_table[player]
    Instance.set_target(ctx.zone, player, creature)
    eventually(fn -> creature(ctx.zone, creature).entity.health < 999_999 end, 10_000, "the Bruiser Bot never hit")
    assert creature(ctx.zone, creature).ai.threat_table[player] > own
    assert_consistent(ctx.zone)
  end

  # -- aggro by level -----------------------------------------------------------------------

  test "a creature grey to the player doesn't aggro; one of its level does", ctx do
    yaw = 0.0
    creature = spawn_creature(ctx.world_id, @pos, health: 100_000, level: 3)
    _high = enter_player(ctx.zone, 14, level: 15, position: ahead(@pos, yaw, 6.0), yaw: yaw, health: 1_000_000)
    Process.sleep(2_500)
    assert creature(ctx.zone, creature).ai.state in [:idle, :patrol], "a grey creature aggroed"

    peer = enter_player(ctx.zone, 15, level: 3, position: ahead(@pos, yaw, -6.0), yaw: yaw, health: 1_000_000)
    eventually(fn -> creature(ctx.zone, creature).ai.target_guid == peer end, 4_000, "never aggroed an equal-level player")
    assert_consistent(ctx.zone)
  end

  # -- stealth ----------------------------------------------------------------------------

  test "a stealthed player walks past a hostile creature; out of stealth it aggroes", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 10, class: 5, level: 15, position: ahead(@pos, yaw, -40.0), yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, @pos, health: 100_000, level: 15)

    cast(ctx.zone, player, {:spell4, @stealth})

    eventually(
      fn -> BezgelorWorld.Zone.PlayerAuras.stealthed?(zone_state(ctx.zone).player_info[player]) end,
      3_000,
      "stealth never applied"
    )

    # Walk to 5 units from it and wait through a few idle ticks.
    move(ctx.zone, player, ahead(@pos, yaw, -5.0), yaw)
    Process.sleep(2_500)
    assert creature(ctx.zone, creature).ai.state in [:idle, :patrol], "aggroed on a stealthed player"

    # Break stealth with an attack on something else... the punch at nothing.
    Instance.default_attack(ctx.zone, player)
    eventually(fn -> not BezgelorWorld.Zone.PlayerAuras.stealthed?(zone_state(ctx.zone).player_info[player]) end, 3_000)
    eventually(fn -> creature(ctx.zone, creature).ai.state == :combat end, 4_000, "never aggroed once visible")
    assert_consistent(ctx.zone)
  end

  # -- duels and creatures -----------------------------------------------------------------

  test "a creature joining a duel kills a duellist for real: dead, ghost, duel over", ctx do
    yaw = 0.0
    a = enter_player(ctx.zone, 11, position: @pos, yaw: yaw, health: 1_000_000)
    b = enter_player(ctx.zone, 12, position: ahead(@pos, yaw, 2.0), yaw: yaw, health: 1_000_000)
    {world_id, instance} = ctx.zone
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance))

    Instance.set_target(ctx.zone, a, b)
    Instance.duel(ctx.zone, a, :initiate)
    eventually(fn -> Enum.any?(collect(100, 12), &match?({:server_duel_challenge, _}, &1)) end, 3_000)
    Instance.duel(ctx.zone, b, :accept)
    Process.sleep(200)
    duel = BezgelorWorld.Zone.Duels.duel_of(:sys.get_state(pid).duels, a)
    send(pid, {:duel_timer, duel.id, :countdown})
    eventually(fn -> zone_state(ctx.zone).player_info[a][:duel_opponent] == b end, 3_000, "duel never started")

    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, -3.0), health: 1_000_000, level: 15)
    Instance.creature_enter_combat(ctx.zone, creature, a)
    eventually(fn -> player(ctx.zone, a).health < 1_000_000 end, 6_000, "the creature never hit")
    set_player_health(ctx.zone, a, 1)

    eventually(fn -> zone_state(ctx.zone).player_info[a].ghost != nil end, 6_000, "the duellist didn't die")
    # (combat flags follow on the next zone tick)
    Process.sleep(600)
    state = assert_consistent(ctx.zone)
    assert player(ctx.zone, b).health > 0
    assert state.player_info[a][:duel_opponent] == nil
    assert state.player_info[b][:duel_opponent] == nil
  end
end
