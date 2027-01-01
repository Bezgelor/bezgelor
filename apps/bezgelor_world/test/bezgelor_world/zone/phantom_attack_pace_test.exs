defmodule BezgelorWorld.Zone.PhantomAttackPaceTest do
  @moduledoc """
  How often a Phantom of Spectral Swarm bites: every 1.12 s at every tier, as in retail's logs
  (docs/design/designed-values.md). They were held to the creatures' minimum of 2.5 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Creatures, Instance, Pets}

  @moduletag timeout: 120_000

  @owner 0x2000_0001
  @tick 250
  @summon_pet 98
  # Tiers 0 to 8: {the ability, its summon, its Phantoms' two attacks}.
  @tiers [
    {36_200, 33_353, [26_385, 26_386]},
    {55_666, 55_674, [55_682, 55_691]}
    | for(n <- 2..8, do: {55_665 + n, 55_673 + n, [55_682 + n, 55_690 + n]})
  ]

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

  # When the first pet of a summon bites, in ms, over `ms` of zone ticks with a foe in reach.
  defp bites(summon, attacks, ms) do
    effect = Enum.find(Store.get_spell4_effects(summon), &(&1.effectType == @summon_pet))
    state = Pets.summon(state(), @owner, %{effect: effect, spell4_id: summon})

    {{:ok, foe}, zone_creatures} =
      Creatures.spawn_dynamic(state.zone_creatures, %{
        creature_id: 2,
        position: [100.0, 0.0, 97.0],
        faction1: 281,
        faction2: 281,
        stat_overrides: [%{stat_id: 10, value: 20.0}]
      })

    start = System.monotonic_time(:millisecond)
    zone_creatures = Creatures.enter_combat(zone_creatures, foe, @owner, start)
    state = put_in(%{state | zone_creatures: zone_creatures}.player_info[@owner][:target], foe)

    {_state, times} =
      Enum.reduce(0..div(ms, @tick), {state, []}, fn n, {state, acc} ->
        {state, casts} = Pets.tick(state, start + n * @tick)
        {state, acc ++ for({_pet, %{spell4_id: id}} <- casts, id in attacks, do: n * @tick)}
      end)

    times
  end

  test "a Phantom of every tier bites every 1.12 s, each bite on the first tick it is due" do
    for {_ability, summon, attacks} <- @tiers do
      # Due at 1120, 2240, 3360, ...: a bite counted from the last one's tick would come every 1250.
      assert {summon, bites(summon, attacks, 9_000)} ==
               {summon, [0, 1_250, 2_250, 3_500, 4_500, 5_750, 6_750, 8_000, 9_000]}
    end
  end

  test "the tiers' spells are Spectral Swarm's, and only the Bruiserbot keeps a beat beside them" do
    for {{ability, summon, [first, second]}, tier} <- Enum.with_index(@tiers, 1) do
      {:ok, spell} = Store.get(:spells, ability)
      assert spell.description == "Esper - Spectral Swarm - Tier #{tier}"
      assert Enum.any?(Store.get_spell4_effects(ability), &(&1.dataBits00 == summon))
      assert Pets.pet_attack(summon) == first
      {:ok, spell} = Store.get(:spells, second)
      assert spell.description == "Esper - Spectral Swarm - Auto Attack #2 - Tier #{tier}"
      # The cooldown group their time comes from.
      assert Store.get_spell_cooldown_time(spell.global_cooldown_id) == 1_000
    end

    firsts = for {_, _, [first, _]} <- @tiers, do: first
    crushes = for %{id: id, base_spell_id: 21_194} <- Store.list(:spells), do: id

    assert for(%{id: id} <- Store.list(:spells), Pets.keeps_beat?(id), do: id) |> Enum.sort() ==
             Enum.sort(firsts ++ crushes)

    # The Figment and the Engineer's bots.
    for {attack, ms} <- [
          {41_906, 1_000},
          {34_521, 2_000},
          {34_429, 2_000},
          {35_503, 3_170},
          {49_983, 3_000}
        ],
        do: assert({attack, Pets.attack_interval(attack)} == {attack, ms})
  end

  # {ms since `from`, opcode, data} of what the owner is sent, for `ms`.
  defp timeline(id, from, ms, acc \\ []) do
    receive do
      {:sent, ^id, opcode, data} ->
        timeline(id, from, ms, [{System.monotonic_time(:millisecond) - from, opcode, data} | acc])
    after
      max(from + ms - System.monotonic_time(:millisecond), 0) -> Enum.reverse(acc)
    end
  end

  for tier <- [0, 4, 8] do
    test "tier #{tier}: the client is sent seven or more bites of each of the three Phantoms in 8.9 s, and the foe is hurt" do
      {ability, _summon, attacks} = Enum.at(@tiers, unquote(tier))
      {zone, world_id} = start_zone()
      id = 7_970_000 + unquote(tier) * 10

      {entity, character, conn} =
        entrant(id, class: 3, level: 50, health: 100_000, position: {1000.0, 10.0, 1000.0})

      :ok = Instance.enter(zone, entity, character, conn)
      owner = entity.guid
      foe = spawn_creature(world_id, {1000.0, 10.0, 996.0}, health: 500_000_000, level: 3)
      Instance.set_target(zone, owner, foe)
      before = creature(zone, foe).entity.health

      from = System.monotonic_time(:millisecond)

      Instance.cast_spell(zone, owner, %{
        spell4_id: ability,
        target_id: foe,
        user_initiated: false
      })

      pets = fn ->
        zone_state(zone).player_info[owner] |> Map.get(:pets, %{}) |> Map.keys() |> Enum.sort()
      end

      phantoms = eventually(fn -> length(pets.()) == 3 && pets.() end)
      for phantom <- phantoms, do: :ok = CreatureViewers.add(phantom, conn)
      on_exit(fn -> CreatureViewers.remove_all(conn) end)

      sent = timeline(id, from, 8_900)

      starts =
        for {at, :server_spell_start, bin} <- sent,
            start = SpellPacketDecode.start(bin),
            start.caster_id in phantoms do
          {start.caster_id, at, start.spell4_id}
        end

      for phantom <- phantoms do
        times = for {^phantom, at, spell4_id} <- starts, spell4_id in attacks, do: at
        assert length(times) in 7..8, "#{phantom} bit at #{inspect(times)}"
        pace = (List.last(times) - hd(times)) / (length(times) - 1)

        assert pace > 1_060 and pace < 1_200,
               "#{phantom} bit every #{round(pace)} ms: #{inspect(times)}"
      end

      assert creature(zone, foe).entity.health < before
    end
  end
end
