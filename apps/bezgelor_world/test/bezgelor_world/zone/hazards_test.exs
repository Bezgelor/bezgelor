defmodule BezgelorWorld.Zone.HazardsTest do
  @moduledoc """
  Idle hazard units cast their spell while a player is in reach (reports 551 and 1058: the
  Exo-Lab 71 beam did nothing; report 1448: a Deradune Cactoid never went off). Each hazard of the designed list is walked
  into in a live zone and must hurt the player; out of reach it must do nothing.
  """
  # Real zone timers.
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{Hazards, Instance, InstanceSupervisor}

  @player EntityId.player(92)
  @at {1000.0, 10.0, 1000.0}

  setup do
    world_id = 950_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  # The captured faction and level of a spawn of the unit.
  defp captured(creature_id) do
    Enum.find_value(BezgelorData.Store.get_all_spawn_zones(), fn zone ->
      Enum.find(zone.creature_spawns, &(&1.creature_id == creature_id))
    end)
  end

  defp hazard(world_id, creature_id, position) do
    spawn = captured(creature_id)
    assert spawn, "no captured spawn of #{creature_id}"
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        %{
          c
          | entity: %{c.entity | creature_id: creature_id, level: 3, faction: spawn.faction1},
            ai: AI.new(position, wander_enabled: false)
        }
        |> Map.put(:spawn_def, %{
          faction1: spawn.faction1,
          faction2: spawn.faction2,
          entity_type: 0
        })
      end)

    guid
  end

  defp enter(zone, faction) do
    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            _ -> loop.(loop)
          end
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: @player,
      type: :player,
      name: "Walker",
      level: 3,
      position: @at,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{
      id: 92,
      name: "Walker",
      race: 1,
      sex: 0,
      class: 1,
      level: 3,
      faction_id: faction
    }

    :ok = Instance.enter(zone, player, character, conn)
    conn
  end

  defp health(zone) do
    {:ok, %Entity{health: health}} = Instance.get_entity(zone, @player)
    health
  end

  defp hurt_within?(zone, full, ms) do
    cond do
      health(zone) < full -> true
      ms <= 0 -> false
      true -> Process.sleep(100) && hurt_within?(zone, full, ms - 100)
    end
  end

  # The player faction each hazard is met by (166 Dominion, 167 Exile).
  for {creature_id, name, faction} <- [
        {36_198, "Eldan Security Beam of Exo-Lab 71", 167},
        {33_874, "Eldan Security Beam of Celestion", 167},
        {31_507, "Snap Trap", 167},
        {39_679, "Strain Mine of the Boiling Cauldron", 166},
        {52_367, "Elderoot Tendril", 167},
        {39_598, "falling rock", 167},
        {38_674, "lightning strike", 167},
        {46_431, "Bee Swarm", 167},
        {23_155, "Cactoid of Deradune", 166},
        {48_281, "Cactoid of the Defile", 167},
        {39_170, "Strainpod of Vitara's Refuge", 166},
        {23_151, "Sunderstone Proximity Mine", 166}
      ] do
    test "the #{name} (#{creature_id}) hurts a player who walks into it", %{
      zone: zone,
      world_id: w
    } do
      conn = enter(zone, unquote(faction))
      full = health(zone)
      guid = hazard(w, unquote(creature_id), {1000.5, 10.0, 1000.0})
      CreatureViewers.add(guid, conn)

      # Long enough for a second cast: a first one can be deflected.
      assert hurt_within?(zone, full, 20_000), "no damage"
      IO.puts("#{unquote(name)}: #{full} -> #{health(zone)}")
    end

    test "the #{name} (#{creature_id}) does nothing to a player out of reach", %{
      zone: zone,
      world_id: w
    } do
      conn = enter(zone, unquote(faction))
      full = health(zone)
      reach = Hazards.all()[unquote(creature_id)].reach
      guid = hazard(w, unquote(creature_id), {1000.0 + reach + 4.0, 10.0, 1000.0})
      CreatureViewers.add(guid, conn)

      refute hurt_within?(zone, full, 2_500)
    end
  end

  # Hazards whose spell no table links to the unit: the spell's base is named for it (#1955, #2067):
  # the unit's name, then the base's name.
  @named_by_base %{
    39_170 => {"Strainpod", "Strainpod Proximity"},
    39_679 => {"Strain Mine", "Strain Mine"},
    23_151 => {"Whitevale - Tract 2 - Q5450 - Q5451 - Ch236", "Sunderstone Mine Explosion"}
  }

  test "every listed hazard casts the spell recorded as its ability, or one named for it" do
    for {creature_id, %{spell: spell}} <- Hazards.all() do
      assert {:ok, row} = BezgelorData.Store.get(:spells, spell)

      case @named_by_base[creature_id] do
        nil ->
          assert spell in BezgelorData.CreatureAbilities.spell_ids(creature_id)

        {name, base_name} ->
          assert {:ok, creature} = BezgelorData.get_creature(creature_id)
          assert String.starts_with?(creature.description, name)
          assert {:ok, base} = BezgelorData.Store.get(:spell4_bases, row.base_spell_id)
          assert BezgelorData.Names.text(base.localizedTextIdName) == base_name
      end
    end
  end

  # The client draws a TelegraphDamage row with targetTypeFlags 0 or 0x2 and neither 0x1000 nor
  # 0x4000 on the cast's primary target, moving with it (WildStar64.exe 0x140546e60). The server
  # must place such a row where that target stands, or the circle the player sees is not where
  # the hit is: the Strainpod's (42183) followed the player while the blast hit round the pod.
  test "every hazard's telegraph the client draws on its target is placed where the target stands" do
    pod = {1000.5, 10.0, 1000.0}

    for {creature_id, %{spell: spell}} <- Hazards.all() do
      {state, players} = in_reach(creature_id, pod)
      assert {_, [{guid, request}]} = Hazards.cast(state, players, 0)
      assert {:ok, spell4} = BezgelorData.Store.get(:spells, spell)

      target_at =
        cond do
          request.target_id == guid -> pod
          request.target_id == @player -> @at
        end

      unit = %{guid: guid, position: pod, rotation: {0.0, 0.0, 0.0}, hit_radius: 0.5}

      telegraphs = Caster.telegraphs(spell4, unit, Map.get(request, :target_position))

      for t <- telegraphs, on_target?(t.telegraph_damage) do
        assert t.position == target_at,
               "#{creature_id} (#{spell}): row #{t.telegraph_damage.id} at #{inspect(t.position)}, " <>
                 "drawn on the target at #{inspect(target_at)}"
      end
    end

    # The Strainpod is its own target: its circle is round the pod, and the walker is hit through it.
    assert Hazards.at_self?(42_183)
    refute Hazards.at_self?(35_998)
  end

  defp on_target?(td) do
    flags = td.telegraphDamageFlags || 0
    ttf = td.targetTypeFlags || 0

    (ttf == 0 or Bitwise.band(ttf, 0x2) != 0) and Bitwise.band(flags, 0x1000) == 0 and
      Bitwise.band(flags, 0x4000) == 0
  end

  # A hazard's state and a walker at `@at` within its reach.
  defp in_reach(creature_id, position) do
    guid = EntityId.build(:creature, 900_001)

    state = %{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: creature_id,
        position: position,
        health: 100,
        max_health: 100
      },
      ai: AI.new(position, wander_enabled: false)
    }

    players = %{@player => %{position: @at, alive?: true, hit_radius: 0.5, faction: 166}}
    {state, players}
  end

  # The Sunderstone mine (#1139): its warning (72840) when a player comes near, its blast (29856) 2 s later.
  test "a mine with a fuse warns first and goes off when the fuse has run out" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid

    assert {armed, [{^guid, %{spell4_id: 72_840, target_id: ^guid}}]} =
             Hazards.cast(mine, near, 0)

    assert {^armed, []} = Hazards.cast(armed, near, 1_900)

    # (whoever has left by then: it goes off all the same)
    assert {spent, [{^guid, %{spell4_id: 29_856, target_id: ^guid}}]} =
             Hazards.cast(armed, %{}, 2_000)

    assert {^spent, []} = Hazards.cast(spent, near, 11_900)
    assert {_, [{^guid, %{spell4_id: 72_840}}]} = Hazards.cast(spent, near, 12_000)
  end

  test "a mine that is disarmed before its fuse has run out does not go off, and later warns again" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    {armed, [_]} = Hazards.cast(mine, near, 0)
    assert {disarmed, []} = Hazards.cast(Map.put(armed, :busy, true), near, 1_000)
    assert {disarmed, []} = Hazards.cast(disarmed, near, 2_500)

    assert {_, [{_, %{spell4_id: 72_840}}]} =
             Hazards.cast(Map.put(disarmed, :busy, false), near, 34_000)
  end

  test "a mine's fuse stands still while a player disarms it, and goes on from there" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid
    disarming = put_in(near[@player][:activating], guid)

    assert {^mine, []} = Hazards.cast(mine, disarming, 0)

    {armed, [_]} = Hazards.cast(mine, near, 0)
    {held, []} = Hazards.cast(armed, disarming, 500)
    assert {^held, []} = Hazards.cast(held, disarming, 9_000)

    # (another unit's use holds nothing)
    elsewhere = put_in(near[@player][:activating], guid + 1)
    {going, []} = Hazards.cast(held, elsewhere, 10_000)
    assert {^going, []} = Hazards.cast(going, elsewhere, 11_400)
    assert {_, [{^guid, %{spell4_id: 29_856, blast: true}}]} = Hazards.cast(going, near, 11_500)
  end

  # The zone does not tick without players: the last one logged out while the mine was armed.
  test "a fuse nobody saw run out goes out, and the mine warns again" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid
    {armed, [_]} = Hazards.cast(mine, near, 0)
    assert {_, [{^guid, %{blast: true}}]} = Hazards.cast(armed, near, 3_000)

    loading = put_in(near[@player][:arriving?], true)
    assert {out, []} = Hazards.cast(armed, loading, 60_000)
    assert {^out, []} = Hazards.cast(out, loading, 60_250)
    assert {_, [{^guid, %{spell4_id: 72_840}}]} = Hazards.cast(out, near, 62_000)
  end

  test "a fuse held by a player who is gone goes out too" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid
    {armed, [_]} = Hazards.cast(mine, near, 0)
    {held, []} = Hazards.cast(armed, put_in(near[@player][:activating], guid), 500)

    # (they come back, or somebody else comes)
    for players <- [put_in(near[@player][:arriving?], true), %{(@player + 1) => near[@player]}] do
      assert {out, []} = Hazards.cast(held, players, 60_000)
      assert {_, [{^guid, %{spell4_id: 72_840}}]} = Hazards.cast(out, near, 60_250)
    end
  end

  test "a blast spares who is still loading" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    assert Hazards.blast(mine, put_in(near[@player][:arriving?], true), 0) == {[@player], []}
    assert {[], [_]} = Hazards.blast(mine, near, 0)
  end

  test "a mine is for its foes only, and spares for 3 s whom another has caught" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    exile = put_in(near[@player][:faction], 167)
    assert {^mine, []} = Hazards.cast(mine, exile, 0)
    assert Hazards.blast(mine, exile, 0) == {[@player], []}

    assert {[], [{@player, 3_000}]} = Hazards.blast(mine, near, 0)
    caught = put_in(near[@player][:blast_respite_until], 3_000)
    assert Hazards.blast(mine, caught, 2_999) == {[@player], []}
    assert {[], [{@player, 6_000}]} = Hazards.blast(mine, caught, 3_000)

    # Out of the circle: not caught, so the next blast is not spared them.
    away = put_in(near[@player][:position], {1006.0, 10.0, 1000.0})
    assert Hazards.blast(mine, away, 0) == {[], []}
  end

  test "a mine's warning is as long as its fuse and its circle as wide as the blast" do
    for {_, %{arm: arm, spell: blast, fuse_ms: ms}} <- Hazards.all() do
      assert {:ok, %{cast_time: ^ms}} = BezgelorData.Store.get(:spells, arm)
      assert radii(arm) == radii(blast)
    end
  end

  defp radii(spell4_id),
    do: for(row <- BezgelorData.Store.get_spell4_telegraphs(spell4_id), do: row.param00)

  test "a scripted unit is left to its script" do
    c = %{entity: %Entity{creature_id: 36_198}}
    assert Hazards.hazard?(c)
    refute Hazards.hazard?(Map.put(c, :script_flags, %{}))
  end
end
