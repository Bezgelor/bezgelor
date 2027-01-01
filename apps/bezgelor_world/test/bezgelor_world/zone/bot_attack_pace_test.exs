defmodule BezgelorWorld.Zone.BotAttackPaceTest do
  @moduledoc """
  How often an Engineer's bots attack (#2911). Their tooltips say it: the Artillerybot (text 390382)
  and the Diminisherbot (390920) "every 2s", the Bruiserbot (392827) "twice every
  $(eff=97895.data03MS)s", 2000 in that row, and the Repairbot (390229) "every 3s". All four were
  held to the creatures' minimum of 2.5 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.{Creatures, Instance, Pets}

  @owner 0x2000_0001
  @tick 250
  @summon_pet 98

  # The summon's Spell4Base, its first tier, the bot's attack and the tooltip's time between two.
  @bots [
    {"Artillerybot", 27_002, 42_814, 34_521, 2_000},
    {"Bruiserbot", 27_082, 42_894, 35_503, 2_000},
    {"Diminisherbot", 27_021, 42_833, 34_429, 2_000},
    {"Repairbot", 26_998, 42_810, 49_983, 3_000}
  ]
  # Shadow Peep's Auto Attack #1, a creature's.
  @creature_attack 4_495

  defp state do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }
  end

  # Summon with the client's own SummonPet row, a hostile creature 3 m ahead as the target, in a fight with the owner.
  defp fight(spell4_id) do
    effect = Enum.find(Store.get_spell4_effects(spell4_id), &(&1.effectType == @summon_pet))
    state = Pets.summon(state(), @owner, %{effect: effect, spell4_id: spell4_id})

    {{:ok, foe}, zone_creatures} =
      Creatures.spawn_dynamic(state.zone_creatures, %{
        creature_id: 2,
        position: [100.0, 0.0, 97.0],
        faction1: 281,
        faction2: 281,
        stat_overrides: [%{stat_id: 10, value: 20.0}]
      })

    zone_creatures = Creatures.enter_combat(zone_creatures, foe, @owner, System.monotonic_time(:millisecond))
    put_in(%{state | zone_creatures: zone_creatures}.player_info[@owner][:target], foe)
  end

  # When the pet casts `attack` over `ms` of zone ticks, in ms since the first tick.
  defp swings(state, attack, ms) do
    start = System.monotonic_time(:millisecond)

    {_state, times} =
      Enum.reduce(0..div(ms, @tick), {state, []}, fn n, {state, acc} ->
        {state, casts} = Pets.tick(state, start + n * @tick)
        {state, acc ++ for({_pet, %{spell4_id: ^attack}} <- casts, do: n * @tick)}
      end)

    times
  end

  test "each bot attacks as often as its tooltip says" do
    for {name, _base, summon, attack, interval} <- @bots do
      assert {name, summon |> fight() |> swings(attack, 3 * interval)} ==
               {name, [0, interval, 2 * interval, 3 * interval]}
    end
  end

  test "every tier of a bot keeps that time" do
    for {name, base, _summon, _attack, interval} <- @bots, tier <- 1..9 do
      {:ok, %{id: summon}} = Store.get_spell4_for_tier(base, tier)

      assert {name, tier, summon |> Pets.pet_attack() |> Pets.attack_interval()} ==
               {name, tier, interval}
    end
  end

  test "the Bruiserbot's time is the one its tooltip reads from its SummonPet rows" do
    for tier <- 1..9 do
      {:ok, %{id: summon}} = Store.get_spell4_for_tier(27_082, tier)
      rows = Enum.filter(Store.get_spell4_effects(summon), &(&1.effectType == @summon_pet))
      interval = summon |> Pets.pet_attack() |> Pets.attack_interval()
      assert rows != []
      assert Enum.all?(rows, &(&1.dataBits03 == interval)), "tier index #{tier}"
    end
  end

  test "a pet with no listed time keeps the creatures' minimum of 2.5 s" do
    assert Pets.attack_interval(@creature_attack) == nil
    refute Pets.keeps_beat?(@creature_attack)

    state = fight(42_814)
    [pet] = Map.keys(state.player_info[@owner].pets)

    zone_creatures =
      Creatures.update(state.zone_creatures, pet, fn c ->
        c
        |> Map.put(:pet_attack, @creature_attack)
        |> Map.put(:pet_attack_interval, nil)
        |> Map.put(:attack_override, @creature_attack)
      end)

    assert swings(%{state | zone_creatures: zone_creatures}, @creature_attack, 7_500) == [0, 2_500, 5_000, 7_500]
  end

  test "in a zone, two bots out together each attack every 2 s" do
    {zone, world_id} = start_zone()
    position = {1000.0, 10.0, 1000.0}

    engineer =
      enter_player(zone, 1, position: position, class: 2, level: 50, health: 100_000_000)

    foe = spawn_creature(world_id, ahead(position, 0.0, 4.0), health: 1_000_000_000, level: 50)
    :ok = Instance.set_target(zone, engineer, foe)

    cast(zone, engineer, {:spell4, 42_814}, engineer, 1)
    eventually(fn -> Pets.pet_of(zone_state(zone), engineer, 42_814) end)
    cast(zone, engineer, {:spell4, 42_894}, engineer, 2)
    eventually(fn -> Pets.pet_of(zone_state(zone), engineer, 42_894) end)

    # What was sent before the clock starts would be timed late.
    collect(0)
    starts = starts(System.monotonic_time(:millisecond) + 7_000, [])

    for attack <- [34_521, 35_503] do
      times = for {at, ^attack} <- starts, do: at
      gaps = times |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> b - a end)

      # A late tick makes one gap longer; none of them is shorter than the tooltip's 2 s.
      assert gaps != [] and Enum.min(gaps) in 1_900..2_400, "#{attack} every #{inspect(gaps)} ms"
    end
  end

  # The spells started until `deadline`: `[{ms, spell4_id}]`.
  defp starts(deadline, acc) do
    receive do
      {:sent, _id, :server_spell_start, data} ->
        {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
        starts(deadline, [{System.monotonic_time(:millisecond), spell4_id} | acc])
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> Enum.reverse(acc)
    end
  end
end
