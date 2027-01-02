defmodule BezgelorWorld.Scripts.PoppinPustulesTest do
  @moduledoc """
  Poppin' Pustules (challenge 992, Western Grimvault): no Parasitic Pustule stood in the Phagelabs, so the challenge
  could not be done. Now 24 stand in each of the two labs, and a killed one pops: who stays beside it is
  blinded, who steps out of the circle is not (`BezgelorWorld.Scripts.PoppinPustules`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.TimeScale
  alias BezgelorWorld.{DesignedSpawns, Faction, Teleporters}
  alias BezgelorWorld.Scripts.PoppinPustules

  @moduletag timeout: 300_000

  @grimvault 1061
  @pustule 50_462
  @challenge 992
  # CCState of the client's blind (Spell4Effects 118766).
  @blind 15
  # The zones of the two labs with the client's area for each (QuestDirection 493): centre and radius.
  @labs [
    {2819, {-829.3, -5380.4}, 185.6},
    {2821, {-387.3, -5403.8}, 202.3}
  ]

  test "24 pustules stand in each lab, inside the client's area, off the pads and apart" do
    spots = spots()
    assert length(spots) == 48

    for {_zone, {cx, cz}, radius} <- @labs do
      assert 24 = Enum.count(spots, fn {x, _, z} -> flat({x, z}, {cx, cz}) <= radius end)
    end

    assert [] = for(a <- spots, b <- spots, a < b, apart(a, b) < 12.0, do: {a, b})

    pads =
      for t <- Teleporters.for_world(@grimvault), do: t.position

    assert pads != []
    assert [] = for(a <- spots, pad <- pads, apart(a, pad) < 30.0, do: {a, pad})

    for side <- [166, 167], do: assert(Faction.disposition(1303, side) == :hostile)
  end

  describe "in the zone" do
    setup do
      zone =
        start_zone(
          world_id: @grimvault,
          instance_id: 992_000 + System.unique_integer([:positive]),
          # (the scripts a live zone runs, the pustules' own among them)
          scripts: nil,
          load_timeout: 120_000
        )

      {:ok, zone: zone}
    end

    test "the first kill starts it, and twenty kills in one lab make gold", %{zone: zone} do
      [first | _] = lab = in_lab(zone, hd(@labs))
      guid = player(zone, first, 2819)
      assert activity(zone, {:challenge, guid, :unlock, @challenge, 1}) == :ok

      for {pustule, n} <- Enum.zip(Enum.take(lab, 19), 1..19) do
        kill(zone, guid, pustule)

        assert eventually(fn -> count(zone, guid) == n end, 3_000),
               "kill #{n} was not counted: #{inspect(count(zone, guid))}"
      end

      kill(zone, guid, Enum.at(lab, 19))
      assert eventually(fn -> count(zone, guid) == nil end, 3_000)

      assert %{completion_count: 1, last_tier: 3} =
               challenges(zone, guid).records[@challenge]

      assert script_errors(zone) == []
    end

    test "a pustule does not fight, and its pop blinds who stays beside it", %{zone: zone} do
      [pustule | _] = in_lab(zone, hd(@labs))
      near = player(zone, pustule, 2819)
      health = player_health(zone, near)
      damage(zone, pustule.entity.guid, near, 1)
      collect_packets_for(2_500)
      assert player_health(zone, near) == health
      assert blinded(zone, near) == false

      kill(zone, near, pustule)
      # (the circle fills for a second)
      assert blinded(zone, near) == false
      assert eventually(fn -> blinded(zone, near) end, 3_000), "the pop blinded nobody"
      assert eventually(fn -> blinded(zone, near) == false end, 8_000), "the blind stayed"
      assert script_errors(zone) == []
    end

    test "a growth on the floor drops nothing, also after it came back", %{zone: zone} do
      TimeScale.put_factor!(100)
      on_exit(fn -> TimeScale.put_factor!(1) end)

      [%{entity: %{guid: unit}} = pustule | _] = in_lab(zone, hd(@labs))
      guid = player(zone, pustule, 2819)
      assert no_loot?(zone, unit)

      kill(zone, guid, pustule)
      opcodes = for {opcode, _data} <- collect_packets_for(1_000), do: opcode
      refute :server_loot_notify in opcodes

      assert eventually(fn -> alive?(zone, unit) end, 15_000), "the pustule did not come back"
      assert no_loot?(zone, unit)
      assert script_errors(zone) == []
    end

    test "who steps out of the circle in time is not blinded", %{zone: zone} do
      [pustule | _] = in_lab(zone, hd(@labs))
      guid = player(zone, pustule, 2819)
      kill(zone, guid, pustule)
      {x, y, z} = pustule.entity.position
      Instance.player_moved(zone, guid, {x + 12.0, y, z}, nil)

      for _ <- 1..12 do
        refute blinded(zone, guid)
        collect_packets_for(250)
      end

      assert script_errors(zone) == []
    end
  end

  test "the pop is the client's: a circle of 6 m, a second to leave it, a blind of 5 s" do
    popped = PoppinPustules.popped()
    assert BezgelorWorld.Script.SpellRows.cast_ms(popped) == 1_000
    assert [%{param00: 6.0}] = BezgelorData.Store.get_spell4_telegraphs(popped)

    assert [%{durationTime: 5_000}] =
             for(
               %{effectType: 4, dataBits00: @blind} = e <-
                 BezgelorData.Store.get_spell4_effects(popped),
               do: e
             )
  end

  # -- helpers ------------------------------------------------------------------------------

  defp spots,
    do:
      for(
        s <- DesignedSpawns.for_world(@grimvault),
        s.creature_id == @pustule,
        do: List.to_tuple(s.position)
      )

  defp in_lab(zone, {_zone, {cx, cz}, radius}) do
    creatures_of(zone, @pustule, {cx, -1035.0, cz}, radius + 20.0)
    |> Enum.filter(fn %{entity: %{position: {x, _, z}}} -> flat({x, z}, {cx, cz}) <= radius end)
    |> Enum.sort_by(& &1.entity.guid)
  end

  defp player(zone, pustule, world_zone) do
    guid =
      enter(zone, connection(),
        id: 992_100 + System.unique_integer([:positive]),
        position: beside(pustule),
        character: [level: 50, faction_id: 166, world_zone_id: world_zone],
        health: 100_000
      )

    on_exit(fn -> Instance.remove_entity(zone, guid) end)
    collect_packets_for(200)
    guid
  end

  defp kill(zone, guid, %{entity: %{guid: unit, health: health}} = pustule) do
    Instance.player_moved(zone, guid, beside(pustule), nil)
    assert {:ok, :killed, _} = damage(zone, unit, guid, health * 10)
  end

  defp no_loot?(zone, unit),
    do: match?(%{script_flags: %{no_loot: true}}, Instance.get_creature(zone, unit))

  defp alive?(zone, unit),
    do: match?(%{entity: %{health: health}} when health > 0, Instance.get_creature(zone, unit))

  defp beside(%{entity: %{position: {x, y, z}}}), do: {x + 2.0, y, z}

  defp info({world, instance}, guid),
    do: :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]

  defp blinded(zone, guid),
    do: Enum.any?(info(zone, guid)[:auras] || %{}, &match?({_, %{cc_state: @blind}}, &1))

  defp player_health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end

  defp count(zone, guid) do
    case challenges(zone, guid).active[@challenge] do
      %{count: count} -> count
      nil -> nil
    end
  end

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp apart({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp flat({ax, az}, {bx, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
