defmodule BezgelorWorld.Zone.SettlerStationBuffsTest do
  @moduledoc """
  The buff of a Settler station from its building to its end, in the Northern Wilds: the Health Station
  ("Settler Template Improvement Activate - Health Pool", Spell4 31494: 15% more health for 20 minutes) and
  the Experience Station ("... - Exp Increase", 25859: 10% more experience for 10 minutes).

  Its spell holds while prerequisite 22735 does: not in a dungeon, raid, adventure, on a PvP map or in a
  Warplot. Before the server read the type of a map, the buff went at the first check, half a second after it
  landed, wherever the player was. The Experience Station's went as it came: its spell removes its own
  Spell4Base after giving the bonus, to take an earlier cast's (`BezgelorWorld.Spell.OwnAuraRemovalTest`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorData.Paths
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Path.{MemoryStore, Settler}
  alias BezgelorWorld.Zone.PlayerQuests

  @moduletag :database
  @moduletag timeout: 300_000

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  @northern_wilds 426
  # The improvement group and the spell of its first tier.
  @health_station {735, 31_494}
  @health_buff 31_494
  @minutes_20 1_200_000
  @experience_station {25, 25_859}
  @experience_buff 25_859
  @minutes_10 600_000

  # A clear spot by the Cucaracha's camp, and one 500 m from it.
  @depot_at {4041.0, -728.0, -5424.0}
  @far {4541.0, -728.0, -5424.0}

  defmodule Driver do
    @moduledoc false
    use BezgelorWorld.Script, name: "SettlerStationDriver"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: :test}}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  test "the Health Station's buff lasts its 20 minutes, also far from the station, and then ends" do
    {zone, guid, character_id} = settler()
    plain = max_health(zone, guid)
    build(zone, guid, character_id, @health_station)
    use_station(zone, guid, @health_station)

    assert eventually(fn -> is_integer(remaining(zone, guid, @health_buff)) end, 5_000)
    assert_in_delta max_health(zone, guid), plain * 1.15, 1.0
    assert_in_delta remaining(zone, guid, @health_buff), @minutes_20, 5_000

    # Twelve checks later, and after the next pulse with the player far away, it is the same buff.
    Instance.player_moved(zone, guid, @far, nil)
    [%{cast_key: cast}] = buffs(zone, guid, @health_buff)
    pulse(zone)
    Process.sleep(3_000)
    assert [%{cast_key: ^cast}] = buffs(zone, guid, @health_buff)
    assert_in_delta remaining(zone, guid, @health_buff), @minutes_20 - 3_000, 5_000
    assert_in_delta max_health(zone, guid), plain * 1.15, 1.0

    # Its last second.
    ends_in(zone, guid, @health_buff, 1_000)
    assert remaining(zone, guid, @health_buff) > 0
    assert eventually(fn -> remaining(zone, guid, @health_buff) == nil end, 5_000)
    assert max_health(zone, guid) == plain
  end

  test "using the station again renews the one buff; standing near it gives none" do
    {zone, guid, character_id} = settler()
    build(zone, guid, character_id, @health_station)
    use_station(zone, guid, @health_station)
    assert eventually(fn -> is_integer(remaining(zone, guid, @health_buff)) end, 5_000)
    boosted = max_health(zone, guid)

    ends_in(zone, guid, @health_buff, 60_000)
    pulse(zone)
    Process.sleep(3_000)
    assert remaining(zone, guid, @health_buff) < 60_000

    use_station(zone, guid, @health_station)
    longer? = fn -> (remaining(zone, guid, @health_buff) || 0) > @minutes_20 - 10_000 end
    assert eventually(longer?, 5_000)
    assert [_one] = buffs(zone, guid, @health_buff)
    assert max_health(zone, guid) == boosted
  end

  test "the Experience Station's bonus lasts its 10 minutes, also far from the station, and then ends" do
    {zone, guid, character_id} = settler()
    build(zone, guid, character_id, @experience_station)
    use_station(zone, guid, @experience_station)

    assert eventually(fn -> is_integer(remaining(zone, guid, @experience_buff)) end, 5_000)
    assert_in_delta remaining(zone, guid, @experience_buff), @minutes_10, 5_000
    assert earned(zone, guid, 100) == 110

    # Using it again renews the one bonus; far from it the bonus stays.
    ends_in(zone, guid, @experience_buff, 60_000)
    use_station(zone, guid, @experience_station)
    longer? = fn -> (remaining(zone, guid, @experience_buff) || 0) > @minutes_10 - 10_000 end
    assert eventually(longer?, 5_000)
    assert [%{cast_key: cast}] = buffs(zone, guid, @experience_buff)
    assert earned(zone, guid, 100) == 110

    Instance.player_moved(zone, guid, @far, nil)
    pulse(zone)
    Process.sleep(3_000)
    assert [%{cast_key: ^cast}] = buffs(zone, guid, @experience_buff)
    assert earned(zone, guid, 100) == 110

    ends_in(zone, guid, @experience_buff, 1_000)
    assert eventually(fn -> remaining(zone, guid, @experience_buff) == nil end, 5_000)
    assert earned(zone, guid, 100) == 100
  end

  test "the station's bonus adds to the others, and does not multiply them" do
    {zone, guid, character_id} = settler()
    build(zone, guid, character_id, @experience_station)
    use_station(zone, guid, @experience_station)
    assert eventually(fn -> is_integer(remaining(zone, guid, @experience_buff)) end, 5_000)
    [station] = buffs(zone, guid, @experience_buff)

    # 2-Step Verification's 5%, and a second bonus of 25% from another spell.
    in_state(zone, fn state ->
      flask = %{
        station
        | effect_unique_id: -1,
          spell4_id: 1,
          reward_bonus: {1, 0.25},
          persistence: []
      }

      update_in(state.player_info[guid], fn info ->
        info |> Map.put(:xp_bonus, 0.05) |> put_in([:auras, -1], flask)
      end)
    end)

    # 100 * (1 + 0.1 + 0.05 + 0.25); multiplied it would be 144.
    assert earned(zone, guid, 100) == 140
  end

  test "the buff stays on a player whose sub-zone is not known yet, or who is in none" do
    zone = start_zone(world_id: @northern_wilds, instance_id: unique())

    guid =
      enter(zone, connection(),
        id: unique(),
        position: {0.0, 0.0, 0.0},
        character: [world_zone_id: 0]
      )

    Instance.cast_spell(zone, guid, %{
      spell4_id: @health_buff,
      target_id: guid,
      user_initiated: false
    })

    Process.sleep(1_000)
    assert [_one] = buffs(zone, guid, @health_buff)
  end

  # Whether the buff is there a second (four checks) after it was cast on a player in the map.
  for {name, world, held?} <- [
        {"the open world", 426, true},
        {"a shiphand mission", 1232, true},
        {"an adventure", 1149, false},
        {"a dungeon", 1336, false},
        {"a raid", 1462, false},
        {"a PvP map", 797, false},
        {"a Warplot", 1610, false}
      ] do
    test "in #{name} the buff #{if held?, do: "stays", else: "does not stay"}" do
      zone = start_zone(world_id: unquote(world), instance_id: unique())

      guid =
        enter(zone, connection(),
          id: unique(),
          position: {0.0, 0.0, 0.0},
          character: [world_zone_id: 35]
        )

      Instance.cast_spell(zone, guid, %{
        spell4_id: @health_buff,
        target_id: guid,
        user_initiated: false
      })

      Process.sleep(1_000)
      assert buffs(zone, guid, @health_buff) != [] == unquote(held?)
    end
  end

  test "a buff that is on a player in a dungeon is taken at the next check, with its health" do
    {zone, guid, character_id} = settler()
    plain = max_health(zone, guid)
    build(zone, guid, character_id, @health_station)
    use_station(zone, guid, @health_station)
    assert eventually(fn -> is_integer(remaining(zone, guid, @health_buff)) end, 5_000)
    [buff] = buffs(zone, guid, @health_buff)

    # Entering another map starts without buffs; this one is put there as if it had come along.
    {:ok, _entity} = Instance.leave(zone, guid)
    dungeon = start_zone(world_id: 1336, instance_id: unique())

    ^guid =
      enter(dungeon, connection(),
        id: character_id,
        position: {0.0, 0.0, 0.0},
        character: [world_zone_id: 35]
      )

    assert buffs(dungeon, guid, @health_buff) == []
    in_state(dungeon, &put_in(&1.player_info[guid][:auras], %{buff.effect_unique_id => buff}))

    assert eventually(fn -> buffs(dungeon, guid, @health_buff) == [] end, 3_000)
    assert max_health(dungeon, guid) == plain
  end

  test "the potions for adventures and dungeons are used only there" do
    for {potion, prerequisite, at_home} <- [{87_129, 43_393, 1149}, {87_130, 43_394, 1336}],
        world <- [426, 1149, 1336] do
      zone = start_zone(world_id: world, instance_id: unique())

      guid =
        enter(zone, connection(),
          id: unique(),
          position: {0.0, 0.0, 0.0},
          character: [world_zone_id: 35]
        )

      request = %{
        spell4_id: potion,
        tier: 1,
        target_id: guid,
        client_cast_id: 1,
        position: {0.0, 0.0, 0.0}
      }

      expected = if world == at_home, do: :started, else: :prerequisite

      assert {potion, world, Instance.use_item(zone, guid, request, prerequisite, %{})} ==
               {potion, world, expected}
    end
  end

  # -- helpers ---------------------------------------------------------------------------

  defp unique, do: 850_000 + System.unique_integer([:positive])

  # A Settler in the Northern Wilds.
  defp settler do
    {_account, character} =
      account_with_character(%{world_id: @northern_wilds, world_zone_id: 35})

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    zone =
      start_zone(
        world_id: @northern_wilds,
        instance_id: unique(),
        scripts: [{:map, [@northern_wilds], Driver, nil}]
      )

    guid =
      enter(zone, connection(),
        id: character.id,
        position: @depot_at,
        character: [active_path: 1, world_zone_id: 35, name: character.name]
      )

    _ = collect_packets(300)
    {zone, guid, character.id}
  end

  # The player brings what the first tier costs to the group's depot and builds it.
  defp build(zone, guid, character_id, {group_id, _spell}) do
    group = Paths.row(:improvement_group, group_id)
    hub = Paths.row(:settler_hub, group.pathSettlerHubId)

    for {item, count} <- Settler.costs(hub, Settler.tier(group, 0)) do
      {:ok, model} = Inventory.create(Inventory.load(character_id), item, count, :path_reward)
      {:ok, _} = Inventory.commit(model)
    end

    [%{id: id}] = for s <- script_list(zone), s.name == "SettlerStationDriver", do: s

    Instance.scripts(
      zone,
      {:trigger, id, :on_signal, [{:spawn, group.creature2IdDepot, @depot_at}, nil]}
    )

    depots = fn -> creatures_of(zone, group.creature2IdDepot, @depot_at, 5.0) end
    [depot | _] = eventually(depots, 3_000)
    Instance.activate_unit(zone, guid, depot.entity.guid)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)
    Instance.path_mission(zone, guid, {:build_tier, group_id, 0})
    assert <<_::binary>> = data = await_packet(:server_path_settler_build_result, 60_000)
    assert {:ok, 0, _} = PacketReader.read_bits(PacketReader.new(data), 32)
  end

  # The player uses what the improvement put up (its activation spell is a 2 s cast).
  defp use_station(zone, guid, {group_id, _spell}) do
    for unit <- state(zone).path_hooks.settler.structures[group_id].guids,
        do: Instance.activate_unit(zone, guid, unit)
  end

  defp state({world_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id))

  defp in_state({world_id, instance_id}, fun),
    do: :sys.replace_state(Instance.via_tuple(world_id, instance_id), fun)

  defp pulse(zone),
    do:
      in_state(
        zone,
        &put_in(&1.path_hooks.settler.next_pulse, System.monotonic_time(:millisecond) - 1)
      )

  # What a kill worth `amount` experience gives the player now (its state is left as it is).
  defp earned(zone, guid, amount) do
    info = state(zone).player_info[guid]

    info =
      put_in(
        info.character,
        Map.merge(info.character, %{
          id: nil,
          account_id: nil,
          total_xp: 0,
          level: 3,
          rest_bonus_xp: 0
        })
      )

    {after_kill, _out} = PlayerQuests.grant_xp(info, amount, 2)
    after_kill.character.total_xp
  end

  defp max_health(zone, guid), do: state(zone).entities[guid].max_health

  defp buffs(zone, guid, spell) do
    for {_id, aura} <- Map.get(state(zone).player_info[guid], :auras, %{}),
        aura.spell4_id == spell,
        do: aura
  end

  # Milliseconds left of the buff, or nil without it.
  defp remaining(zone, guid, spell) do
    case buffs(zone, guid, spell) do
      [] -> nil
      auras -> Enum.max(Enum.map(auras, & &1.expires_at)) - System.monotonic_time(:millisecond)
    end
  end

  defp ends_in(zone, guid, spell, ms) do
    at = System.monotonic_time(:millisecond) + ms

    in_state(zone, fn state ->
      update_in(state.player_info[guid].auras, fn auras ->
        Map.new(auras, fn
          {id, %{spell4_id: ^spell} = aura} -> {id, %{aura | expires_at: at}}
          other -> other
        end)
      end)
    end)
  end
end
