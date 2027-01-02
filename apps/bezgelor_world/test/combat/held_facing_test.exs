defmodule BezgelorWorld.Combat.HeldFacingTest do
  @moduledoc """
  A creature that cannot act does not turn. One stunned from behind by the hit that opens the fight turns to the
  player when it is free (GitHub #1502). Its viewers' clients keep turning it to the unit it was
  told to face (SetRotationFaceUnit), so under a crowd control that stops it acting (a stun, a
  knockdown, a Moment of Opportunity) it is sent the facing it has (SetRotation), and it is told to
  face its target again when the crowd control ends (`CreatureCombat`, `freeze_facing/3`). A unit
  whose script says `turns_while_held` is left alone.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance
  alias BezgelorWorld.Zone.PlayerAuras

  # Kick: a knockdown.
  @kick 38017
  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp turns(packets, guid) do
    for {:server_entity_command, data} <- packets,
        %{guid: ^guid, commands: commands} = SpellPacketDecode.entity_command(data),
        {kind, _} = command <- commands,
        kind in [:set_rotation, :face_unit],
        do: command
  end

  defp fight(ctx, flags) do
    player = enter_player(ctx.zone, 1, position: @pos, yaw: 0.0, health: 1_000_000)
    at = ahead(@pos, 0.0, 3.0)
    creature = spawn_creature(ctx.world_id, at, health: 100_000)
    view(creature, zone_state(ctx.zone).player_info[player].connection)
    if flags, do: :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :script_flags, flags))
    Instance.creature_enter_combat(ctx.zone, creature, player)

    eventually(fn -> {:face_unit, player} in turns(collect(200, 1), creature) end, 8_000, "the creature never faced the player")
    {player, creature, at}
  end

  defp held?(zone, creature), do: BezgelorWorld.Spell.Auras.cc_states(Map.get(creature(zone, creature), :auras, %{})) != []

  test "a knocked-down creature holds the facing it has, and faces its target again after", ctx do
    {player, creature, {x, _, z}} = fight(ctx, nil)
    {px, _, pz} = @pos
    toward = :math.atan2(-(px - x), -(pz - z))

    flush_sent()
    cast(ctx.zone, player, @kick, creature)
    eventually(fn -> held?(ctx.zone, creature) end, 3_000, "the Kick did not hold the creature")

    held = eventually(fn -> (t = turns(collect(200, 1), creature)) != [] && t end, 3_000, "no turn command while held")
    assert [{:set_rotation, yaw}] = held
    assert_in_delta yaw, toward, 0.01
    assert_in_delta creature(ctx.zone, creature).cc_facing, toward, 0.01

    # While it lasts nothing turns it: the player walks round it and no command follows.
    Instance.player_moved(ctx.zone, player, {x + 3.0, 10.0, z}, {0.0, 0.0, 0.0})
    later = collect(600, 1)
    if held?(ctx.zone, creature), do: assert(turns(later, creature) == [])

    # Free again: it faces its target.
    eventually(fn -> not held?(ctx.zone, creature) end, 8_000)
    eventually(fn -> {:face_unit, player} in turns(collect(200, 1), creature) end, 3_000, "it did not face its target again")
    refute Map.has_key?(creature(ctx.zone, creature), :cc_facing)
    assert_consistent(ctx.zone)
  end

  # A hit that stuns for 4 s at 5 m, no cast time (Spell4 5854). (A stun without damage starts no fight.)
  @stun {:spell4, 5_854}
  # Stealth (Spell4 46073).
  @stealth {:spell4, 46_073}

  # The player opens the fight from behind a creature that has not seen anybody (`passive`: it starts no fight itself).
  for {name, opener, stealth?} <- [
        {"a stun", @stun, false},
        {"a knockdown", @kick, false},
        {"a stun out of stealth", @stun, true}
      ] do
    @opener opener
    @from_stealth stealth?
    test "#{name} from behind does not turn a creature round: it faces the player once it is free", ctx do
      player = enter_player(ctx.zone, 1, position: @pos, yaw: 0.0, health: 1_000_000)
      creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 100_000)
      :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :script_flags, %{passive: true}))
      view(creature, zone_state(ctx.zone).player_info[player].connection)

      if @from_stealth do
        cast(ctx.zone, player, @stealth)
        stealthed? = fn -> PlayerAuras.stealthed?(zone_state(ctx.zone).player_info[player]) end
        eventually(stealthed?, 3_000, "the player is not in stealth")
      end

      flush_sent()
      cast(ctx.zone, player, @opener, creature, 2)
      eventually(fn -> held?(ctx.zone, creature) end, 3_000, "the opener did not hold the creature")

      # Several ticks under it: whatever it is sent keeps the heading it was made with (yaw 0, away from the player).
      held = turns(collect(1_200, 1), creature)
      assert Enum.all?(held, fn turn -> match?({:set_rotation, yaw} when abs(yaw) < 0.01, turn) end), inspect(held)
      assert held?(ctx.zone, creature)
      assert creature(ctx.zone, creature).ai.state == :combat

      eventually(fn -> not held?(ctx.zone, creature) end, 9_000, "the crowd control did not end")
      faces? = fn -> {:face_unit, player} in turns(collect(200, 1), creature) end
      eventually(faces?, 3_000, "it did not turn to the player")
      assert_consistent(ctx.zone)
    end
  end

  # Wrathbone (2026-12-10): a chase begun the moment his channel broke went on, in place, through his Moment of Opportunity.
  test "a creature held while it moves stops where it has got to", ctx do
    {player, creature, {x, y, z} = at} = fight(ctx, nil)
    cast(ctx.zone, player, @kick, creature)
    eventually(fn -> held?(ctx.zone, creature) end, 3_000, "the Kick did not hold the creature")

    # a move under way as the crowd control holds it (a chase the tick before)
    now = System.monotonic_time(:millisecond)
    far = {x, y, z + 40.0}

    :ok =
      Instance.update_creature(ctx.zone, creature, fn c ->
        c |> Map.put(:move, %{from: at, to: far, started_at: now, arrives_at: now + 20_000}) |> then(&%{&1 | entity: %{&1.entity | position: far}})
      end)

    eventually(fn -> creature(ctx.zone, creature).move == nil end, 1_500, "it went on moving while held")
    assert held?(ctx.zone, creature)
    {_, _, stopped_z} = creature(ctx.zone, creature).entity.position
    assert stopped_z < z + 10.0, "it was put at the end of its move, not where it stopped"
  end

  # Wrathbone (2026-12-10): killed in his Moment of Opportunity, his corpse stood in its pose instead of dying.
  test "a creature killed while held: its viewers are told the crowd control ended, then that it died", ctx do
    {player, creature, _at} = fight(ctx, nil)
    cast(ctx.zone, player, @kick, creature)
    eventually(fn -> held?(ctx.zone, creature) end, 3_000, "the Kick did not hold the creature")
    flush_sent()

    Instance.damage_creature(ctx.zone, creature, player, 10_000_000)
    ops = for {op, _} <- collect(500, 1), op in [:server_entity_cc_state_remove, :server_entity_death_state], do: op
    assert [:server_entity_cc_state_remove | _] = ops, "no crowd control removal before the death: #{inspect(ops)}"
    assert :server_entity_death_state in ops
  end

  test "a unit whose script says turns_while_held is not sent a facing", ctx do
    {player, creature, _at} = fight(ctx, %{turns_while_held: true})

    flush_sent()
    cast(ctx.zone, player, @kick, creature)
    eventually(fn -> held?(ctx.zone, creature) end, 3_000, "the Kick did not hold the creature")

    assert turns(collect(1_000, 1), creature) == []
    refute Map.has_key?(creature(ctx.zone, creature), :cc_facing)
  end
end
