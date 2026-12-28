defmodule BezgelorWorld.Spell.EpiphanyTest do
  @moduledoc """
  GitHub #2911: Epiphany's tooltip (texts 769823 to 769831) says "After 5s the thought seed manifests healing the
  target and up to 5 allies ... and generating $(eff=229002.data01rawint) Psi Point", and no Psi Point ever came.
  229002 is the row of Spell4 87530 ("Focus Point Add (1) - Caster - Combat Check"), which no row of Epiphany casts.

  The chain the client's rows do give is held here too: the press (Spell4Base 63408) plants a seed (63024) in the
  nearest ally of its lane ahead, whose heal (63025) comes 5 s later; from Tier 4 the seed carries a Defense, and the
  Tier 8 heal plants lesser seeds (88291), which heal (88292) 2.5 s later.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DesignedLinks, PlayerProperties}

  @tiers Enum.to_list(88_558..88_566)
  @t0 88_558
  @t4 88_562
  @t8 88_566
  @point 87_530
  # When the seed's heal lands after the press: its row's delayTime, 5 s, and up to 100 ms (some tiers land 100 ms late).
  @manifests 5_000..5_100
  @psi_points 6
  @assault 35
  @support 36

  @esper 0x2000_0001
  @ally 0x2000_0002
  @pos {100.0, 0.0, 100.0}

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  defp player(guid, position, opts \\ []) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 30_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties:
        Map.merge(PlayerProperties.base(3, 50), %{
          @assault => Keyword.get(opts, :assault, 100.0),
          @support => Keyword.get(opts, :support, 1_000.0)
        }),
      alive?: true,
      class: 3,
      vitals: %{15 => 1_000.0},
      abilities: [],
      action_set: [],
      auras: [],
      in_combat?: Keyword.get(opts, :in_combat?, true)
    }
  end

  # Every action of one cast by the first of `units` and of what it leads to, as `{ms after the press, action}`.
  defp play(spell4_id, [esper | _] = units) do
    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    request = %{spell4_id: spell4_id, user_initiated: true}
    {state, actions} = Caster.cast(Caster.new(), request, esper, 0, world)
    follow(state, Enum.map(actions, &{0, &1}), esper, world, [])
  end

  defp follow(_state, [], _esper, _world, done), do: Enum.reverse(done)

  defp follow(state, queue, esper, world, done) do
    [{now, action} = entry | rest] = Enum.sort_by(queue, &due/1)

    case action do
      {:schedule, ms, id} ->
        {state, more} = Caster.execute(state, id, esper, now + ms, world)
        follow(state, rest ++ Enum.map(more, &{now + ms, &1}), esper, world, done)

      {:delayed_cast, ms, request} ->
        {state, more} = Caster.cast(state, request, esper, now + ms, world)
        follow(state, rest ++ Enum.map(more, &{now + ms, &1}), esper, world, [entry | done])

      _ ->
        follow(state, rest, esper, world, [entry | done])
    end
  end

  defp due({now, {kind, ms, _}}) when kind in [:schedule, :delayed_cast], do: now + ms
  defp due({now, _action}), do: now

  defp psi(played),
    do: for({ms, {:modify_vital, guid, @psi_points, n}} <- played, do: {ms, guid, n})

  defp heals(played),
    do: for({ms, {:heal, guid, n}} when n > 0 <- played, uniq: true, do: {ms, guid})

  defp healed_at(played, guid),
    do: Enum.find_value(heals(played), fn {ms, g} -> if g == guid, do: ms end)

  defp auras(played), do: for({_ms, {:apply_aura, guid, aura}} <- played, do: {guid, aura})

  describe "the Psi Point" do
    test "every tier gives the Esper one, when the seed manifests" do
      for spell4_id <- @tiers do
        played = play(spell4_id, [player(@esper, @pos), player(@ally, ahead(10.0))])

        assert at = healed_at(played, @ally), "spell #{spell4_id}"
        assert at in @manifests, "spell #{spell4_id}"
        assert [{^at, @esper, 1}] = psi(played), "spell #{spell4_id}"
      end
    end

    test "Tier 8's lesser seeds give none of their own" do
      allies = for n <- 0..2, do: player(@ally + n, ahead(10.0 + n))
      played = play(@t8, [player(@esper, @pos) | allies])

      assert length(for {_, {:delayed_cast, _, %{spell4_id: 88_292}}} <- played, do: 1) == 3
      assert [{at, @esper, 1}] = psi(played)
      assert at in @manifests
    end

    # The point's own cast prerequisite, 43986, as for Bolster.
    test "none with the greater or an equal Assault Power, nor out of combat" do
      for opts <- [[assault: 2_000.0], [assault: 1_000.0], [in_combat?: false]] do
        played = play(@t0, [player(@esper, @pos, opts), player(@ally, ahead(10.0))])

        assert healed_at(played, @ally) in @manifests
        assert psi(played) == [], inspect(opts)
      end
    end

    test "none when no ally took the seed" do
      assert psi(play(@t0, [player(@esper, @pos)])) == []
      assert psi(play(@t0, [player(@esper, @pos), player(@ally, ahead(-10.0))])) == []
    end

    test "the link is the seed's heal alone" do
      esper = player(@esper, @pos)

      linked =
        for %{id: id, base_spell_id: base} = spell4 <- Store.list(:spells),
            base in [63_408, 63_024, 63_025, 63_177, 63_178],
            @point in DesignedLinks.on_finish_if_met(spell4, esper),
            do: id

      assert Enum.sort(linked) == [87_963 | Enum.to_list(88_079..88_086)]
    end
  end

  describe "the seed" do
    test "goes to the nearest ally of the lane ahead, and to no one behind or beyond it" do
      seeded = fn units ->
        for {_, {:delayed_cast, 5_000, %{spell4_id: 88_082} = request}} <- play(@t4, units),
            do: request.target_id
      end

      esper = player(@esper, @pos)

      assert seeded.([esper, player(@ally, ahead(20.0)), player(@ally + 1, ahead(10.0))]) == [
               @ally + 1
             ]

      assert seeded.([esper, player(@ally, ahead(-10.0))]) == []
      assert seeded.([esper, player(@ally, ahead(60.0))]) == []
    end

    test "heals its ally and those within 6 m, not one farther off" do
      units = [
        player(@esper, @pos),
        player(@ally, ahead(10.0)),
        player(@ally + 1, ahead(14.0)),
        player(@ally + 2, ahead(25.0))
      ]

      healed = heals(play(@t0, units))
      assert Enum.sort(for {_, guid} <- healed, do: guid) == [@ally, @ally + 1]
      assert Enum.all?(healed, fn {ms, _} -> ms in @manifests end)
    end

    test "carries the Defense from Tier 4, for its 5 s" do
      units = [player(@esper, @pos), player(@ally, ahead(10.0))]
      assert auras(play(@t0, units)) == []

      defense =
        for {guid, %{spell4_id: 88_074} = aura} <- auras(play(@t4, units)), do: {guid, aura}

      assert Enum.sort(for {_, aura} <- defense, do: aura.modifier.property) == [159, 160, 161]

      for {guid, aura} <- defense do
        assert guid == @ally
        assert aura.duration == 5_000
        assert_in_delta aura.modifier.percentage, 0.9, 0.001
      end
    end

    test "at Tier 8 plants a lesser seed that heals 2.5 s later, and not below it" do
      units = [player(@esper, @pos), player(@ally, ahead(10.0))]

      assert [{first, @ally}, {second, @ally}] = heals(play(@t8, units))
      assert first in @manifests
      assert (second - first) in 2_500..2_600

      # The rank below.
      assert [{_, @ally}] = heals(play(88_565, units))
    end
  end
end

defmodule BezgelorWorld.Spell.EpiphanyZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @psi_points 6

  test "in a zone: the Psi Point comes with the heal, 5 s after the press" do
    {{world, instance} = zone, world_id} = start_zone()
    esper = enter_player(zone, 1, class: 3, level: 50, position: @pos, health: 1_000_000)

    ally =
      enter_player(zone, 2,
        class: 1,
        level: 50,
        position: ahead(@pos, 0.0, 5.0),
        health: 1_000_000
      )

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 10_000_000, level: 50)

    # Telekinetic Strike hits the creature, which takes the Esper on.
    cast(zone, esper, {:spell4, 32_893}, mob, 1)

    eventually(
      fn -> MapSet.member?(zone_state(zone).players_in_combat, esper) end,
      5_000,
      "never entered combat"
    )

    Process.sleep(1_500)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[esper], fn info ->
        %{
          info
          | properties: Map.merge(info.properties, %{35 => 0.0, 36 => 1_000.0}),
            vitals: Map.put(info.vitals, @psi_points, 0)
        }
      end)
    end)

    :ok = Instance.update_entity(zone, ally, &%{&1 | health: 1_000})
    psi = fn -> zone_state(zone).player_info[esper].vitals[@psi_points] end

    cast(zone, esper, {:spell4, 88_558}, ally, 2)
    Process.sleep(3_500)
    assert psi.() == 0
    before = player(zone, ally).health

    # More than the ally regenerates in the time.
    eventually(
      fn -> player(zone, ally).health > before + 1_500 end,
      3_000,
      "the seed never healed"
    )

    eventually(fn -> psi.() == 1 end, 1_000, "no Psi Point came with the heal")
  end
end
