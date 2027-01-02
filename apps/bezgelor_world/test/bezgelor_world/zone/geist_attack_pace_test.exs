defmodule BezgelorWorld.Zone.GeistAttackPaceTest do
  @moduledoc """
  How often the Esper's Geist (Spell4Base 21743) attacks (#2911). The tooltips of its nine tiers (texts 291623 and
  490557 to 490564) say "every 2.25s for $(eff=74415.durationMS)s"; it was held to the creatures' minimum of 2.5 s.
  Which spell it swings is not checked here: the pace is the summon's, whichever it is.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance, Pets}

  @owner 0x2000_0001
  @tick 250
  @summon_pet 98
  @interval 2_250

  @geist_base 21_743
  @geist_t0 36_155
  @geist 32_944
  @tooltips [291_623 | Enum.to_list(490_557..490_564)]
  # Its tier's own attacks, "Esper - Pet - Geist - Auto Attack #1" and "#2".
  @geist_attacks [36_174, 39_044]
  # The other Esper pets' summons: Spectral Swarm (no listed time) and the Figment (one second).
  @swarm_summon 55_674
  @figment_summon 41_775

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

  # Summon with the client's own SummonPet row, a hostile creature 3 m ahead as the target.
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

    put_in(%{state | zone_creatures: zone_creatures}.player_info[@owner][:target], foe)
  end

  # When the pet attacks over `ms` of zone ticks, in ms since the first tick.
  defp swings(state, ms) do
    start = System.monotonic_time(:millisecond)

    {_state, times} =
      Enum.reduce(0..div(ms, @tick), {state, []}, fn n, {state, acc} ->
        {state, casts} = Pets.tick(state, start + n * @tick)
        {state, acc ++ for({_pet, _cast} <- casts, do: n * @tick)}
      end)

    times
  end

  defp geist_summons do
    for tier <- 1..9 do
      {:ok, %{id: id}} = Store.get_spell4_for_tier(@geist_base, tier)
      id
    end
  end

  test "the tooltip of every tier says 2.25 s" do
    for id <- @tooltips do
      text = BezgelorData.get_text!(id)
      assert text =~ "Manifest a Geist", "text #{id}"
      assert text =~ "magic damage every 2.25s for", "text #{id}"
    end
  end

  test "a Geist of any tier attacks every 2.25 s" do
    for summon <- geist_summons() do
      assert {summon, summon |> fight() |> swings(3 * @interval)} ==
               {summon, [0, @interval, 2 * @interval, 3 * @interval]}
    end
  end

  test "it attacks seven times in its 15 s" do
    assert @geist_t0 |> fight() |> swings(17_000) == for(n <- 0..6, do: n * @interval)
  end

  test "the other Esper pets keep their times" do
    assert @swarm_summon |> fight() |> swings(7_500) == [0, 2_500, 5_000, 7_500]
    assert @figment_summon |> fight() |> swings(3_000) == [0, 1_000, 2_000, 3_000]
  end

  test "of all the summons, only the Geist's nine have this time" do
    summons =
      for %{id: id} <- Store.list(:spells),
          Enum.any?(Store.get_spell4_effects(id), &(Map.get(&1, :effectType) == @summon_pet)),
          interval = Pets.summon_interval(id),
          do: {id, interval}

    assert Enum.sort(summons) == geist_summons() |> Enum.sort() |> Enum.map(&{&1, @interval})
  end

  describe "in a zone" do
    setup do
      {zone, world_id} = start_zone()
      position = {1000.0, 10.0, 1000.0}

      conn = connection(1)

      esper =
        enter_player(zone, 1,
          connection: conn,
          position: position,
          class: 3,
          level: 50,
          health: 100_000_000
        )

      near = ahead(position, 0.0, 4.0)
      {:ok, zone: zone, world_id: world_id, conn: conn, esper: esper, near: near}
    end

    test "the Geist attacks its owner's target every 2.25 s", ctx do
      foe = spawn_creature(ctx.world_id, ctx.near, health: 1_000_000_000, level: 50)
      :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
      :ok = Instance.set_target(ctx.zone, ctx.esper, foe)
      cast(ctx.zone, ctx.esper, {:spell4, @geist_t0}, ctx.esper, 1)
      eventually(fn -> Pets.pet_of(zone_state(ctx.zone), ctx.esper, @geist_t0) end, 12_000)

      gaps = gaps(@geist_attacks ++ CreatureCombat.auto_attacks(@geist), 10_000)
      # A late tick makes a gap longer, so the shortest one tells the pace.
      assert length(gaps) >= 2 and Enum.min(gaps) in 2_150..2_400, "every #{inspect(gaps)} ms"
    end

    test "a creature with the Geist's body that is nobody's pet keeps the creatures' 2.5 s",
         ctx do
      wild =
        spawn_creature(ctx.world_id, ctx.near, creature_id: @geist, health: 1_000_000, level: 50)

      # Its casts are sent to those who see it.
      view(wild, ctx.conn)
      :ok = Instance.creature_enter_combat(ctx.zone, wild, ctx.esper)
      gaps = gaps(CreatureCombat.auto_attacks(@geist), 12_000)
      assert length(gaps) >= 2 and Enum.min(gaps) >= 2_410, "every #{inspect(gaps)} ms"
    end
  end

  # The ms between the starts of any of `spells` that the player is sent in the next `ms`.
  defp gaps(spells, ms) do
    # What was sent before the clock starts would be timed late.
    collect(0)

    (System.monotonic_time(:millisecond) + ms)
    |> starts(spells, [])
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [a, b] -> b - a end)
  end

  defp starts(deadline, spells, acc) do
    receive do
      {:sent, _id, :server_spell_start, data} ->
        {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)

        starts(
          deadline,
          spells,
          if(spell4_id in spells, do: [System.monotonic_time(:millisecond) | acc], else: acc)
        )
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> Enum.reverse(acc)
    end
  end
end
