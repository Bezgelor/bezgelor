defmodule BezgelorWorld.Combat.ClassKits50Test do
  @moduledoc """
  The whole kit of a level 50 character of each class in a real zone instance (`BezgelorWorld.ClassKit`): `ClassKitsTest`
  goes to level 15, this one to level 50.

    * Every ability, also those an AMP or the Primal Matrix gives, is cast at tier index 1 and at the highest. Each cast
      has a zone, a player and a creature of its own, so no cooldown, bot or buff of the cast before stands in its way.
      It must start, and the zone's combat state must be consistent afterwards.
    * Every AMP of the class is put on a level 50 player as the zone does it. One that asks for nothing must be on the
      player then.

  What was seen of each cast (damage, healing, a buff or debuff, a new unit, a move) is printed. A cast of which nothing
  was seen is no failure, since some only act in a situation this test does not make: the list says where to look.

  About 20 minutes, so it runs on demand:

      cd apps/bezgelor_world
      mix test test/combat/class_kits_50_test.exs --include sweep
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{AmpWire, ClassKit}
  alias BezgelorWorld.Spell.{CastMethod, EffectCoverage}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :sweep
  @moduletag timeout: 1_200_000

  @pos {1000.0, 10.0, 1000.0}
  @creature_health 50_000_000

  # Resource1 (Kinetic Energy, Volatility, Psi Points, Actuators), Suit Power, Spell Power, Focus.
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}]

  # The buff an ability (Spell4Base) asks for, the same at every tier: Atomic Spear, Breaching Strikes, Analyze Weakness,
  # Quick Burst, Atomize, Feedback, Dual Shock and Flame Burst.
  @ready %{
    18_360 => 50_150,
    18_580 => 54_378,
    23_183 => 39_407,
    25_673 => 58_451,
    25_692 => 54_913,
    26_059 => 70_459,
    47_807 => 59_037,
    30_666 => 69_706
  }

  setup do
    previous = Application.fetch_env(:bezgelor_world, :innate_passives)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :innate_passives, value)
        :error -> Application.delete_env(:bezgelor_world, :innate_passives)
      end
    end)

    packet_log()
    :ok
  end

  # A level 50 player in an empty zone. The class's own passives do not run while it enters, so that nothing but the
  # buff given below makes an ability ready; the abilities ask for that buff all the same.
  defp enter(class, id) do
    {zone, world_id} = start_zone()
    Application.put_env(:bezgelor_world, :innate_passives, false)
    player = enter_player(zone, id, class: class, level: 50, position: @pos, health: 1_000_000)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    {zone, world_id, player}
  end

  defp leave({world_id, instance}), do: InstanceSupervisor.stop_instance(world_id, instance)

  defp auras(unit),
    do: unit |> Map.get(:auras) |> Kernel.||(%{}) |> Map.values() |> MapSet.new(& &1.spell4_id)

  defp started?(data, ids, player) do
    r = PacketReader.new(data)
    {:ok, _cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    spell4 in ids and caster == player
  end

  defp refusal(data, n) do
    r = PacketReader.new(data)
    {:ok, client_id, r} = PacketReader.read_uint32(r)
    {:ok, _spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, result, _} = PacketReader.read_bits(r, 9)
    if client_id == n, do: [result], else: []
  end

  defp await(id, player, ids, n, deadline, seen \\ []) do
    packets = collect(100, id)
    seen = seen ++ packets

    refusals =
      Enum.flat_map(packets, fn {op, d} ->
        if op == :server_spell_cast_result, do: refusal(d, n), else: []
      end)

    cond do
      Enum.any?(packets, fn {op, d} -> op == :server_spell_start and started?(d, ids, player) end) ->
        {:started, seen}

      refusals != [] ->
        {{:refused, refusals}, seen}

      System.monotonic_time(:millisecond) > deadline ->
        {:no_answer, seen}

      true ->
        await(id, player, ids, n, deadline, seen)
    end
  end

  defp look(zone, player, creature) do
    state = zone_state(zone)
    entity = state.entities[player]
    target = state.zone_creatures.creatures[creature]

    %{
      hurt: target.entity.health,
      health: entity.health,
      position: entity.position,
      buffs: auras(state.player_info[player]),
      debuffs: auras(target)
    }
  end

  defp moved?({x, _, z}, {x2, _, z2}), do: abs(x - x2) + abs(z - z2) > 1.0

  # What changed between two looks, in words.
  defp signs(before, later, packets) do
    for {word, true} <- [
          damage: later.hurt < before.hurt,
          healing: later.health > before.health,
          buff: not MapSet.subset?(later.buffs, before.buffs),
          debuff: not MapSet.subset?(later.debuffs, before.debuffs),
          move: moved?(before.position, later.position),
          unit: Enum.any?(packets, &(elem(&1, 0) == :server_entity_create))
        ],
        do: word
  end

  defp lasts_ms(spell4),
    do: max(Map.get(spell4, :cast_time) || 0, Map.get(spell4, :channel_max_time) || 0)

  defp cast_one(class, id, ability, tier) do
    {zone, world_id, player} = enter(class, id)

    creature =
      spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: @creature_health, level: 50)

    view(creature, zone_state(zone).player_info[player].connection)
    Instance.set_target(zone, player, creature)
    {:ok, spell4} = Store.get_spell4_for_tier(ability.base, tier)

    # In a fight, as Fixation asks for, with every resource full and half the health, so that a heal shows.
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, player, 1)
    eventually(fn -> MapSet.member?(zone_state(zone).players_in_combat, player) end)
    for {vital, amount} <- @resources, do: Instance.change_vital(zone, player, vital, amount)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: max(div(&1.max_health, 2), 1)})

    if ready = @ready[ability.base] do
      Instance.cast_spell(zone, player, %{
        spell4_id: ready,
        target_id: player,
        user_initiated: false
      })

      eventually(fn -> ready in auras(zone_state(zone).player_info[player]) end)
    end

    before = look(zone, player, creature)
    flush_sent()

    Instance.cast_spell(zone, player, %{
      spell4_base_id: ability.base,
      tier: tier,
      target_id: creature,
      client_cast_id: 1
    })

    alternate = Map.get(Store.get_spell4_aura(spell4.id), :spell4IdMechanicAlternateSpell)
    deadline = System.monotonic_time(:millisecond) + 3_000
    {outcome, packets} = await(id, player, [spell4.id, alternate], 1, deadline)

    # A ChargeRelease spell is let go after a moment.
    if outcome == :started and CastMethod.of(spell4) == 7 do
      Process.sleep(600)
      Instance.release_spell(zone, player, ability.base)
    end

    # Short buffs are gone at the end, damage may come only then: look twice.
    packets = packets ++ collect(400, id)
    early = signs(before, look(zone, player, creature), packets)
    packets = packets ++ collect(lasts_ms(spell4) + 1_200, id)
    late = signs(before, look(zone, player, creature), packets)

    assert_consistent(zone, grace_ms: 800)
    leave(zone)
    %{id: spell4.id, name: spell4.description, outcome: outcome, seen: Enum.uniq(early ++ late)}
  end

  for {class, name} <- ClassKit.classes() do
    test "#{name}: every ability starts at tier index 1 and at the highest" do
      class = unquote(class)
      name = unquote(name)
      ranks = for ability <- ClassKit.abilities(class), tier <- ability.tiers, do: {ability, tier}

      casts =
        for {{ability, tier}, n} <- Enum.with_index(ranks, 1),
            do: cast_one(class, class * 1_000 + n, ability, tier)

      nothing = for %{outcome: :started, seen: []} = cast <- casts, do: {cast.id, cast.name}

      refused =
        for %{outcome: outcome} = cast <- casts,
            outcome != :started,
            do: {cast.id, cast.name, outcome}

      IO.puts("\n#{name}: #{length(casts) - length(refused)} of #{length(casts)} casts started")

      for cast <- casts,
          do:
            IO.puts(
              "  #{cast.id} #{cast.name}: #{inspect(cast.outcome)} #{Enum.join(cast.seen, ", ")}"
            )

      IO.puts("  nothing seen of: #{inspect(nothing, pretty: true)}")

      assert refused == [], "abilities that did not start: #{inspect(refused, pretty: true)}"
      assert Enum.any?(casts, &(:damage in &1.seen)), "no cast of the kit hurt the creature"
    end

    test "#{name}: every AMP that asks for nothing is on the player who takes it" do
      class = unquote(class)
      {zone, _world_id, player} = enter(class, class * 1_000 + 500)
      # The spell of an AMP that gives an ability is the ability, which the player casts.
      actives = for {spell4, _amp} <- AmpWire.gated_rows(class), do: spell4

      absent =
        for %{id: id, spell4IdAugment: spell} <- ClassKit.amps(class),
            spell not in actives,
            not on?(zone, player, spell),
            do: {id, spell, ClassKit.name(spell), conditional?(spell)}

      waiting = for {amp, spell, name, true} <- absent, do: {amp, spell, name}

      IO.puts(
        "\n#{unquote(name)}: AMPs not on the player, with a condition: #{inspect(waiting, pretty: true)}"
      )

      missing = for {amp, spell, name, false} <- absent, do: {amp, spell, name}

      assert missing == [],
             "AMPs that do not stay on the player: #{inspect(missing, pretty: true)}"
    end
  end

  # Put on alone and taken off again: two steps of one AMP series would replace each other.
  defp on?(zone, player, spell) do
    put_on(zone, player, [], [spell])
    there = seen_within?(zone, player, spell, System.monotonic_time(:millisecond) + 1_000)
    put_on(zone, player, [spell], [])
    there
  end

  # The message the zone sends itself when a player's AMPs change (`Zone.SpecHooks`).
  defp put_on({world_id, instance}, player, off, on),
    do:
      send(
        GenServer.whereis(Instance.via_tuple(world_id, instance)),
        {:spec_auras, player, off, on}
      )

  defp seen_within?(zone, player, spell, deadline) do
    cond do
      spell in auras(zone_state(zone).player_info[player]) ->
        true

      System.monotonic_time(:millisecond) > deadline ->
        false

      true ->
        Process.sleep(50)
        seen_within?(zone, player, spell, deadline)
    end
  end

  # Does the spell wait for something: a prerequisite on a row or on the whole buff, or no row that lasts and runs?
  defp conditional?(spell) do
    rows = Store.get_spell4_effects(spell)

    Enum.any?([Store.get_spell4_aura(spell) | rows], &asks?/1) or
      not Enum.any?(rows, &(EffectCoverage.outcome(&1) == :handled))
  end

  defp asks?(row) do
    Enum.any?(row, fn {key, value} ->
      String.starts_with?(Atom.to_string(key), "prerequisiteId") and value not in [0, nil]
    end)
  end
end
