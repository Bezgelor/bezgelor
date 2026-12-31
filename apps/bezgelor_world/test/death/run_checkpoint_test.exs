defmodule BezgelorWorld.RunCheckpointTest do
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.{Death, Instances}
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts, as: Maps
  alias BezgelorWorld.Scripts.StormtalonsLair, as: Lair
  alias BezgelorWorld.Zone.{CommandHooks, DeathHooks, Scripts, TeleporterHooks}

  @key {:map, Lair, nil}
  @before_invoker {-47.25, -8.71, 143.59}
  @before_aethros {-300.98, 10.53, 244.38}
  @before_stormtalon {114.21, -17.13, 321.24}

  defp zone(id) do
    state = %{
      zone_id: 382,
      instance_id: id,
      players_in_combat: MapSet.new(),
      entities: %{},
      player_info: %{}
    }

    {_, run} = Lair.on_load(Context.new(state, @key, nil, nil, %{}, %{}, 0))
    Map.put(state, :scripts, %Scripts{instances: %{@key => %{state: run, type: :map}}})
  end

  defp step(state, hook, args) do
    ctx = Context.new(state, @key, nil, state.scripts.instances[@key].state, %{}, %{}, 100)

    case apply(Lair, hook, args ++ [ctx]) do
      {_, run} -> put_in(state.scripts.instances[@key].state, run)
      _ -> state
    end
  end

  defp walk(state, at) do
    player = %Entity{guid: 1, type: :player, position: at, health: 100, max_health: 100}
    step(%{state | entities: %{1 => player}, player_info: %{1 => %{}}}, :update, [250])
  end

  defp kill(state, id),
    do: step(state, :on_unit_death, [%{type: :creature, creature_id: id}, nil])

  defp signal(state, name), do: step(state, :on_signal, [name, nil])
  defp point(state), do: TeleporterHooks.escape_checkpoint(state, 1)

  test "only the current approach counts; the middle crypt activates on engagement and survives reset" do
    for {invoker, aethros} <- [{17_160, 17_166}, {33_405, 32_703}] do
      fresh = zone(52)
      refute point(walk(fresh, @before_stormtalon))
      refute point(signal(fresh, :aethros_engaged))
      refute point(fresh |> kill(aethros) |> kill(invoker) |> walk(@before_stormtalon))
      refute point(walk(%{fresh | players_in_combat: MapSet.new([1])}, @before_invoker))
      first = walk(fresh, {-48.0, -8.34, 120.0})
      assert {:ok, %{position: @before_invoker}, _} = point(first)
      second = kill(first, invoker)
      assert point(second) == point(first)
      pulled = signal(second, :aethros_engaged)
      assert {:ok, %{position: @before_aethros}, _} = point(pulled)
      wiped = signal(pulled, :aethros_reset)
      assert point(wiped) == point(pulled)
      assert point(walk(wiped, @before_stormtalon)) == point(wiped)

      assert {:ok, %{position: @before_stormtalon}, _} =
               point(wiped |> kill(aethros) |> signal(:arena_entered))

      last = wiped |> kill(aethros) |> walk(@before_stormtalon) |> signal(:arena_entered)
      assert {:ok, %{position: @before_stormtalon}, _} = point(last)
      assert point(last |> walk(@before_invoker) |> signal(:aethros_engaged)) == point(last)
      refute point(%{last | zone_id: 2980})
    end
  end

  defp replacement(state, at) do
    id = 800_000 + System.unique_integer([:positive])
    guid = EntityId.player(id)
    info = %{character: %{id: id}, connection: self(), ghost: %{}}

    record = %{
      place: :instance,
      options: Death.flag(:holocrypt),
      cost: 0,
      ghost_guid: 0,
      caster_request: nil,
      force_at: nil,
      countdown_until: System.monotonic_time(:millisecond),
      token: make_ref()
    }

    state = %{
      state
      | entities: %{guid => %{position: at, zone_id: 382}},
        player_info: %{guid => info}
    }

    {guid, Map.put(state, :death, %{guid => record})}
  end

  defp release(state, guid, how) do
    revive = fn state, _, :holocrypt, _ -> state end

    case how do
      :manual ->
        DeathHooks.resurrect(state, guid, :holocrypt, revive)

      :forced ->
        DeathHooks.info(state, {:force, guid, state.death[guid].token}, revive)

      :stuck ->
        id = state.player_info[guid].character.id
        token = make_ref()
        state = put_in(state.player_info[guid].ghost, nil)
        state = Map.put(state, :stuck, %{guid => %{token: token, bind: nil, character_id: id}})
        CommandHooks.stuck_fire(state, guid, token)
        BezgelorWorld.Stuck.Cooldowns.clear(id)
    end
  end

  test "a replacement gets the latest point at release even beside it; a separate run keeps its entrance" do
    entrance = BezgelorData.Instances.start(BezgelorData.Instances.for_world(382)).position

    for how <- [:manual, :forced, :stuck],
        {run, expected} <- [
          {walk(zone(52), @before_invoker), @before_aethros},
          {zone(53), entrance}
        ],
        how != :stuck or run.instance_id == 52 do
      {guid, state} = replacement(run, expected)

      state =
        if state.instance_id == 52,
          do: state |> kill(17_160) |> signal(:aethros_engaged),
          else: state

      release(state, guid, how)
      assert_received {:teleport_to, %{world_id: 382, position: ^expected} = location}
      if how != :stuck, do: assert(location.world_change)

      session = %{
        world_id: 382,
        instance_id: state.instance_id,
        instance_settings: %{difficulty: 2}
      }

      assert {:ok, resolved} = Instances.destination(session, location)
      assert resolved.instance_id == state.instance_id
      assert resolved.instance == session.instance_settings
      assert {:error, _} = Instances.destination(%{session | instance_id: 54}, location)
      refute_received {:run, _, _, _}
    end
  end

  test "before any unlock, stuck at the entrance still exits" do
    entrance = BezgelorData.Instances.start(BezgelorData.Instances.for_world(382)).position
    {guid, state} = replacement(zone(53), entrance)
    release(state, guid, :stuck)
    assert_received {:run, _, _, _}
    refute_received {:teleport_to, _}
  end

  test "every other registered dungeon and raid honors earned progress from the entrance" do
    hut = BezgelorData.Instances.for_world(2980)["routes"]["rooms"]["hut_hut"]
    ritual = %{downed: MapSet.new(["shallaos"]), ritual: :running}
    final = %{done: MapSet.new(["system_daemons"]), route: :oculus, seal_open: true}

    for {world, script, run} <- [
          {3173, Maps.ProtogamesAcademy, %{place: "review"}},
          {2980, Maps.UltimateProtogames, %{index: 5, complete: false, room: %{cfg: hut}}},
          {1336, Maps.RuinsOfKelVoreth, %{checkpoint: :forge}},
          {1263, Maps.Skullcano, %{crypt: :terraformer}},
          {1271, Maps.SanctuaryOfTheSwordmaiden, ritual},
          {1462, Maps.GeneticArchives, %{route: :hub}},
          {3040, Maps.InitializationCoreY83, %{door_open: true, door_credited: true}},
          {1333, Maps.Datascape, final},
          {3032, Maps.RedmoonTerror, %{stage: 7}}
        ] do
      entrance = BezgelorData.Instances.start(BezgelorData.Instances.for_world(world)).position
      assert {:ok, %{position: destination}, _} = script.checkpoint(run)
      refute destination == entrance
      scripts = %Scripts{instances: %{{:map, script, nil} => %{state: run, disabled: false}}}
      state = %{zone(52) | zone_id: world, scripts: scripts}

      for how <- [:manual, :forced, :stuck] do
        {guid, player} = replacement(state, entrance)
        release(player, guid, how)

        assert_received {:teleport_to,
                         %{world_id: ^world, position: ^destination, recovery_instance_id: 52}}

        refute_received {:run, _, _, _}
      end
    end
  end

  test "group combat holds both releases and cancels an already waiting stuck move" do
    {guid, state} = replacement(walk(zone(52), @before_invoker), @before_invoker)
    id = state.player_info[guid].character.id
    other = id + 10_000_000
    {:ok, group} = Manager.form_group([id, other], id)
    on_exit(fn -> Manager.leave_group(id, group) end)
    fighting = %{state | players_in_combat: MapSet.new([EntityId.player(other)])}
    for how <- [:manual, :forced, :stuck], do: release(fighting, guid, how)
    refute_received {:teleport_to, _}
    refute_received {:run, _, _, _}
  end
end
