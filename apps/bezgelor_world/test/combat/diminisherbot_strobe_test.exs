defmodule BezgelorWorld.Combat.DiminisherbotStrobeTest do
  @moduledoc """
  The Diminisherbot's Strobe against its tooltip (text 390920 and one per tier): technology damage to 5 foes
  every 1 s for 4 s, and a 10 m field that Snares the foes in it, from where the bot has gone. At Tier 8
  (text 491783) it also pulls them to the bot when it starts.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.DesignedLinks
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @diminisherbot 27_021
  # "Strobe - Move", "Strobe - Base" and "Strobe - Aura" (Spell4Base).
  @move 47_622
  @strobe_base 27_143
  @field 35_782
  # The Spell4 of Tier 8's pull (text 491783): row 133812, a Pull on 5 foes within 10 m.
  @pull 56_076
  @snare 21
  # The client's count for a 4 s channel with a pulse every 1 s (`Spell.CastMethod`): at 0, 1, 2, 3 and 4 s.
  @pulses 5
  @health 1_000_000_000

  setup do
    {zone, world_id} = start_zone()

    engineer =
      enter_player(zone, 1,
        class: 2,
        position: @pos,
        level: 50,
        health: 100_000_000,
        report: false
      )

    %{zone: zone, world_id: world_id, engineer: engineer}
  end

  # The foes stand where they are put, so that only the distances decide who is hit.
  defp foe(world_id, distance) do
    guid = spawn_creature(world_id, ahead(@pos, 0.0, distance), level: 50, health: @health)

    :ok =
      Instance.update_creature(
        {world_id, 1},
        guid,
        &Map.put(&1, :script_flags, %{stationary: true})
      )

    guid
  end

  defp at_tier({world, instance}, engineer, tier) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[engineer].spec, fn spec ->
        %{
          spec
          | sets: Map.update!(spec.sets, spec.active, &%{&1 | tiers: %{@diminisherbot => tier}})
        }
      end)
    end)
  end

  defp summon(zone, engineer) do
    cast(zone, engineer, @diminisherbot, engineer)

    bot =
      eventually(fn ->
        case Map.keys(zone_state(zone).player_info[engineer][:pets] || %{}) do
          [bot] -> bot
          _ -> nil
        end
      end)

    # The button is Strobe while the bot is out; past the summon's 1 s cooldown.
    Process.sleep(1200)
    bot
  end

  defp strobe(zone, engineer, target) do
    Instance.set_target(zone, engineer, target)
    cast(zone, engineer, @diminisherbot, target, 2)
  end

  defp place(zone, guid), do: creature(zone, guid).entity.position

  defp lost(zone, guid), do: @health - creature(zone, guid).entity.health

  # Each distinct health seen on the way down is one hit.
  defp hits(zone, guid, ms) do
    stop = System.monotonic_time(:millisecond) + ms

    Stream.repeatedly(fn ->
      Process.sleep(20)
      lost(zone, guid)
    end)
    |> Stream.take_while(fn _ -> System.monotonic_time(:millisecond) < stop end)
    |> Enum.uniq()
    |> Enum.count(&(&1 > 0))
  end

  defp snare(zone, guid) do
    zone
    |> creature(guid)
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find(&(&1[:cc_state] == @snare))
  end

  test "each tier of the bot's move casts the same tier of Strobe and of its field" do
    links = fn base ->
      Enum.flat_map(1..9, &DesignedLinks.on_finish(%{base_spell_id: base, tier_index: &1}))
    end

    assert links.(@move) == [42_958 | Enum.to_list(56_039..56_046)]
    assert links.(@strobe_base) -- [@pull] == [55_049 | Enum.to_list(56_064..56_071)]
    assert links.(@field) == []
  end

  test "only the last tier of Strobe casts the pull, before its field" do
    links = &DesignedLinks.on_finish(%{base_spell_id: @strobe_base, tier_index: &1})

    assert links.(9) == [@pull, 56_071]
    for tier <- 1..8, do: refute(@pull in links.(tier), "tier index #{tier} casts the pull")
  end

  test "at the last tier the foes round the bot are pulled to it when Strobe starts", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    at_tier(zone, engineer, 9)
    npc = foe(world_id, 15.0)
    near = foe(world_id, 21.0)
    far = foe(world_id, 32.0)
    far_at = place(zone, far)
    bot = summon(zone, engineer)
    strobe(zone, engineer, npc)

    # Before the channel's second pulse.
    eventually(
      fn -> lost(zone, near) > 0 end,
      5_000,
      "Strobe did not hit the foe beside its target"
    )

    eventually(
      fn -> Telegraph.distance(place(zone, near), place(zone, bot)) < 2.0 end,
      800,
      "Strobe did not pull the foe beside its target"
    )

    assert Telegraph.distance(place(zone, npc), place(zone, bot)) < 2.0
    assert place(zone, far) == far_at, "Strobe pulled a foe 17 m from its target"
  end

  test "at the tier before the last Strobe pulls no one", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    at_tier(zone, engineer, 8)
    npc = foe(world_id, 15.0)
    near = foe(world_id, 21.0)
    near_at = place(zone, near)
    summon(zone, engineer)
    strobe(zone, engineer, npc)

    assert %{spell4_id: 56_070} = eventually(fn -> snare(zone, near) end, 5_000)
    assert hits(zone, near, 1_500) > 0
    assert place(zone, near) == near_at
  end

  test "the bot goes to the target, hits the foes round it every 1 s and Snares them for 4 s", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    npc = foe(world_id, 15.0)
    near = foe(world_id, 21.0)
    far = foe(world_id, 32.0)
    bot = summon(zone, engineer)
    assert lost(zone, near) == 0, "the bot hurt the foe beside its target before Strobe"
    strobe(zone, engineer, npc)

    assert %{spell4_id: 55_049, caster_guid: ^bot} =
             eventually(
               fn -> snare(zone, near) end,
               5_000,
               "Strobe did not Snare the foe beside its target"
             )

    assert %{spell4_id: 55_049} = snare(zone, npc)

    # Only Strobe reaches the foe beside the target: the bot's own attack hits one.
    count = hits(zone, near, 5_500)
    assert count == @pulses, "Strobe hit the foe beside its target #{count} times"
    assert lost(zone, npc) > 0, "Strobe did not hit its target"
    refute snare(zone, near), "the Snare outlasts its 4 s"
    assert lost(zone, far) == 0, "Strobe hit a foe 17 m from its target"
    refute snare(zone, far), "a foe 17 m from the target is Snared"
  end

  test "at the last tier Strobe is the summoned bot's rank", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    at_tier(zone, engineer, 9)
    npc = foe(world_id, 15.0)
    near = foe(world_id, 21.0)
    summon(zone, engineer)
    strobe(zone, engineer, npc)

    assert %{spell4_id: 56_071} =
             eventually(
               fn -> snare(zone, near) end,
               5_000,
               "Strobe did not Snare the foe beside its target"
             )

    assert hits(zone, near, 5_500) == @pulses
  end

  test "with no foe to go to, the bot does not Strobe", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    # Out of the button's 25 m, but inside a 10 m circle round nobody the bot goes to.
    behind = foe(world_id, -8.0)
    summon(zone, engineer)

    # The foe fights its owner, whom the bot has begun to help on Assist: Passive, and its shots land.
    Instance.pet_order(zone, engineer, {:stance, 0, 4})
    Process.sleep(1_000)
    before = lost(zone, behind)
    strobe(zone, engineer, 0)

    Process.sleep(3_000)
    assert lost(zone, behind) == before, "Strobe hit a foe the button did not find"
    refute snare(zone, behind)
  end
end
