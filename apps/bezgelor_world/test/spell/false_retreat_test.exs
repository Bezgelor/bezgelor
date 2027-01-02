defmodule BezgelorWorld.Spell.FalseRetreatTest do
  @moduledoc """
  The Stalker's False Retreat (player reports 672 "False Retreat does not port you back" and 1715
  "The dash away works, but the return pin moves towards you and can't be returned to").

  Client data: tooltip 317268 "1st Press: Drop a marker at your position for 5s and leap backwards
  15m. 2nd Press: Leap back to your marker, dealing ... physical damage and Knocking Down 5 foes
  within 8m". The first press (Spell4 39246, tiers 60280-60287) summons the marker, Creature2 35444
  "Stalker - Fluff", for 5 s (SummonPet 85571) and leaps 15 m back (ForcedMove kind 4). The second
  press is "Return" 39252 (60288-60296): its only Proxy row (targetFlags 4, one cast) casts "Return
  Proxy" 39254 (60298-60305: ForcedMove kind 9, to its target), which casts "Damage Proxy" 39255
  (60306-60313; Spell4AoeTargetConstraints 299: 5 targets, 0-8 m) 500 ms later: damage and a 2 s
  Knockdown. That the Return's target is the caster's own marker, and that the damage is centred
  on it, is not in the data (designed).
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{Entity, Telegraph}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{Creatures, Pets}

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @false_retreat 23_587
  @marker 35_444
  @player 0x2000_0001

  defp flat({x, _, z}, {px, _, pz}), do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)

  # -- the second press, in the Caster ------------------------------------------------------

  defp player(position) do
    %{
      guid: @player,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 10,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(5, 10) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
      alive?: true,
      class: 5,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # `distance` m along the player's facing from `from` (negative: behind).
  defp along(from, distance), do: Telegraph.point_for_telegraph(from, @yaw + :math.pi() / 2, distance)

  defp creature(n, position, attrs) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 3,
        health: 5_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        vitals: %{}
      },
      attrs
    )
  end

  # The marker as the zone has it after the first press: the owner's pet, where the press was.
  defp marker(owner \\ @player),
    do: creature(9, @pos, %{faction: 166, creature_id: @marker, owner_guid: owner, entity_type: 24})

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  defp run(caster, request, unit, now, world, until) do
    {caster, actions} = Caster.cast(caster, request, unit, now)
    drain(caster, unit, Enum.map(actions, &{now, &1}), [], world, until)
  end

  defp drain(caster, _unit, [], done, _world, _until), do: {caster, Enum.reverse(done)}

  defp drain(caster, unit, [{t, action} | rest], done, world, until) do
    case action do
      {:schedule, delay, id} when t + delay <= until ->
        {caster, more} = Caster.execute(caster, id, unit, t + delay, world)
        queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world, until)

      {:delayed_cast, delay, request} when t + delay <= until ->
        {caster, more} = Caster.cast(caster, request, unit, t + delay)
        queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world, until)

      {:impact, delay, _target, landed, _blocked} when t + delay <= until ->
        queue = Enum.sort_by(rest ++ Enum.map(landed, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world, until)

      _ ->
        drain(caster, unit, rest, [{t, action} | done], world, until)
    end
  end

  # First press at @pos, then the second 1 s later from 15 m behind with `units` about.
  defp both_presses(units, tier \\ 1) do
    request = %{spell4_base_id: @false_retreat, tier: tier}
    {caster, first} = run(Caster.new(), request, player(@pos), 0, world([]), 900)
    back = along(@pos, -15.0)
    {_caster, second} = run(caster, request, player(back), 1_000, world(units), 10_000)
    {first, second, back}
  end

  defp moves(timed), do: for({t, {:forced_move, @player, to}} <- timed, do: {t, to})
  defp successes(timed), do: for({_t, {:spell_success, id, _hit}} <- timed, do: id)
  defp damaged(timed), do: for({_t, {:damage, guid, amount, _}} <- timed, amount > 0, uniq: true, do: guid)

  defp knocked_down(timed),
    do: for({_t, {:apply_aura, guid, %{cc_state: 8}}} <- timed, uniq: true, do: guid)

  describe "the second press" do
    test "leaps back to the marker, and knocks down the foes within 8 m of it (reports 672, 1715)" do
      near = creature(1, along(@pos, 3.0), %{})
      far = creature(2, along(@pos, 12.0), %{})
      {first, second, back} = both_presses([marker(), near, far])

      # The first press: 15 m back, as before.
      assert [{_t, to}] = moves(first)
      assert_in_delta flat(to, back), 0.0, 0.01

      assert [{_t, to}] = moves(second)
      assert flat(to, @pos) <= 1.5 + 0.01
      assert 39_254 in successes(second)
      assert 39_255 in successes(second)
      assert near.guid in damaged(second)
      assert near.guid in knocked_down(second)
      refute far.guid in damaged(second)
      refute far.guid in knocked_down(second)
    end

    test "tier 9 returns through its own Return Proxy (60305) and Damage Proxy (60313)" do
      {_first, second, _back} = both_presses([marker()], 9)

      assert [{_t, to}] = moves(second)
      assert flat(to, @pos) <= 1.5 + 0.01
      assert 60_305 in successes(second)
      assert 60_313 in successes(second)
    end

    test "control: another player's marker is not returned to" do
      {_first, second, _back} = both_presses([marker(0x2000_0002)])
      assert moves(second) == []
    end

  end

  # -- the circle of the first press ----------------------------------------------------------

  # The client draws a target-placed row on the unit the start names as primary target, and moves it
  # along with that unit. A field unit (Creature2 4064, invisible) stands still.
  describe "the circle where the leap back will land (#1686)" do
    test "the data: the one row drawn after the Go is the target's, 8 m for the 5 s of the marker" do
      for tier <- 1..9 do
        {:ok, spell4} = Store.get_spell4_for_tier(@false_retreat, tier)
        assert Store.spell4_positional_unit(spell4) == 4064

        assert [%{targetTypeFlags: 2, param00: 8.0, telegraphTimeEndMs: 5_000}] =
                 for(
                   td <- Store.get_spell4_telegraphs(spell4.id),
                   Bitwise.band(td.displayFlags, 0xC) != 0,
                   do: td
                 )
      end
    end

    test "is drawn on a still, invisible unit at the Stalker's feet, not on the Stalker" do
      request = %{spell4_base_id: @false_retreat, client_cast_id: 7, confirm_cast: true}
      {_caster, actions} = Caster.cast(Caster.new(), request, player(@pos), 0)

      assert [{:spawn_field_unit, field} | _] = actions
      assert %{creature_id: 4064, position: @pos, owner: @player} = field

      # the Stalker's own client, and everyone else's
      confirm = packet(actions, :to_caster, :server_spell_confirm_cast)
      start = packet(actions, :to_others, :server_spell_start)
      assert Decode.confirm(confirm).primary_target_id == field.guid
      assert Decode.start(start).primary_target_id == field.guid
    end

    test "stays for the 5 s of the marker, and goes with the end of the cast" do
      request = %{spell4_base_id: @false_retreat, tier: 1}
      {caster, actions} = Caster.cast(Caster.new(), request, player(@pos), 0)
      timed = timers(caster, player(@pos), Enum.map(actions, &{0, &1}), [])

      assert [guid] = for({_t, {:spawn_field_unit, %{guid: guid}}} <- timed, do: guid)
      assert [gone_at] = for({t, {:despawn_field_unit, ^guid}} <- timed, do: t)
      assert gone_at in 5_000..6_000
    end
  end

  defp packet(actions, to, opcode) do
    assert [payload] = for({^to, ^opcode, payload} <- actions, do: payload)
    payload
  end

  # Every timer of a cast nobody interrupts, in order, for 10 s.
  defp timers(_caster, _unit, [], done), do: Enum.reverse(done)

  defp timers(caster, unit, [{t, action} | rest], done) do
    {caster, more, at} =
      case action do
        {:schedule, ms, id} when t + ms <= 10_000 ->
          {caster, more} = Caster.execute(caster, id, unit, t + ms, world([]))
          {caster, more, t + ms}

        {:schedule_threshold, ms, id} when t + ms <= 10_000 ->
          {caster, more} = Caster.threshold_expired(caster, id, unit, t + ms)
          {caster, more, t + ms}

        {:schedule_finish, ms, id} when t + ms <= 10_000 ->
          {caster, more} =
            Caster.finish_due(caster, id, &auras_left(done, id, &1, t + ms), t + ms)

          {caster, more, t + ms}

        _ ->
          {caster, [], t}
      end

    queue = Enum.sort_by(rest ++ Enum.map(more, &{at, &1}), &elem(&1, 0))
    timers(caster, unit, queue, [{t, action} | done])
  end

  # Until when `guids` hold an aura of the cast `id`, as the zone says it (`Caster.finish_due/4`): the row of 5 s that
  # changes the Stalker's bar is one, and the cast lasts as long.
  defp auras_left(done, id, guids, now) do
    ends =
      for {at, {:apply_aura, guid, %{cast_id: ^id, duration: ms}}} <- done,
          guid in guids,
          do: at + ms

    case Enum.max(ends, fn -> 0 end) do
      last when last > now -> {:until, last}
      _ -> :none
    end
  end

  # -- the marker, in Zone.Pets ---------------------------------------------------------------

  defp zone_state do
    entity = %Entity{guid: @player, type: :player, position: @pos, rotation: {0.0, 0.0, 0.0}, level: 20}

    %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@player => entity},
      player_info: %{@player => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }
  end

  defp summon(state, spell4_id, creature_id, duration),
    do: Pets.summon(state, @player, %{effect: %{dataBits00: creature_id, durationTime: duration}, spell4_id: spell4_id, cast_root: 1})

  # The owner runs 15 m away, then a few seconds of pet ticks.
  defp owner_runs(state) do
    now = System.monotonic_time(:millisecond)
    state = put_in(state.entities[@player].position, {100.0, 0.0, 85.0})
    {state, _} = Enum.reduce(0..12, {state, []}, fn n, {state, _} -> Pets.tick(state, now + n * 250) end)
    {state, now + 12 * 250 + 3_000}
  end

  defp where(state, guid, at),
    do: BezgelorWorld.Zone.CreatureCombat.current_position(state.zone_creatures.creatures[guid], at)

  describe "the marker" do
    test "is dropped at the Stalker's feet and stays there while the Stalker moves (report 1715)" do
      state = summon(zone_state(), 39_246, @marker, 5_000)
      [guid] = Map.keys(state.player_info[@player].pets)
      assert_in_delta flat(state.zone_creatures.creatures[guid].entity.position, @pos), 0.0, 0.01

      {state, later} = owner_runs(state)
      assert_in_delta flat(where(state, guid, later), @pos), 0.0, 0.5
    end

    test "control: a class pet (a Spectral Swarm Phantom) still follows its owner" do
      state = summon(zone_state(), 55_674, 52_772, 10_000)
      [guid] = Map.keys(state.player_info[@player].pets)

      {state, later} = owner_runs(state)
      assert flat(where(state, guid, later), {100.0, 0.0, 85.0}) < 6.0
    end
  end
end
