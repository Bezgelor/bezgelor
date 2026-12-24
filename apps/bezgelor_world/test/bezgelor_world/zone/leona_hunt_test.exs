defmodule BezgelorWorld.Zone.LeonaHuntTest do
  @moduledoc """
  Leona Kaspikan (Creature2 31080, Woodhaven, Celestion) is `creature2IdStart` of
  PathExplorerScavengerHunt 66, the Exile Explorer mission 1716 "Celestial Alchemist"
  (scavenger hunt, episode 257, Celestion 248). Her Creature2 row names no quest, gossip,
  vendor or activate spell, and her CreationTypeEnum is 10, so she is a Simple unit, as the
  captured spawn has her (entity type 10, faction 171).

  The client gives a unit its scavenger hunt start activation (0x22) from the player's path
  state alone (`0x140571850`, called from `0x140479560` for an Explorer): the unit's creature
  links to a hunt whose mission (type 13) the player has, not completed and not started. So an
  Exile Explorer in Woodhaven must be given mission 1716, neither completed nor started, and
  using her must start the hunt and list its three clues.
  """
  use BezgelorWorld.ScriptCase

  import Bitwise
  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :database

  @leona 31_080
  @hunt_mission 1716
  @woodhaven 1571
  @simple 10
  @exile_faction 171
  # Report 309: where the player stood.
  @report_position {1143.5, -951.6, -2380.4}

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script, name: "LeonaTestSpawner"

    @impl true
    def on_signal({:spawn, creature_id, position, opts}, _data, _ctx),
      do: [{:spawn, creature_id, position, Map.put(opts, :tag, :test)}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  defp spawn_at(zone, creature_id, position, opts) do
    [%{id: spawner}] = for s <- script_list(zone), s.name == "LeonaTestSpawner", do: s

    Instance.scripts(
      zone,
      {:trigger, spawner, :on_signal, [{:spawn, creature_id, position, opts}, nil]}
    )

    [c | _] = eventually(fn -> creatures_of(zone, creature_id, position, 5.0) end, 3_000)
    c.entity.guid
  end

  # The missions of a ServerPathEpisodeProgress (episode 14 bits, mission count 16 bits,
  # then per mission: id 15, completed 1, objective flags 32, state flags 32 bits).
  defp episode_missions(data) do
    r = PacketReader.new(data)
    {:ok, _episode, r} = PacketReader.read_bits(r, 14)
    {:ok, count, r} = PacketReader.read_bits(r, 16)

    {missions, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 15)
        {:ok, completed, r} = PacketReader.read_bits(r, 1)
        {:ok, _objectives, r} = PacketReader.read_bits(r, 32)
        {:ok, state, r} = PacketReader.read_bits(r, 32)
        {{id, %{completed: completed, state: state}}, r}
      end)

    Map.new(missions)
  end

  test "an Exile Explorer in Woodhaven has Leona's hunt and starts it at her" do
    {_account, character} =
      account_with_character(%{
        world_id: 51,
        world_zone_id: @woodhaven,
        race: 1,
        faction_id: 167
      })

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    world_id = 965_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Spawner, nil}])
    conn = connection()

    guid =
      enter(zone, conn,
        id: character.id,
        position: @report_position,
        character: [
          active_path: 3,
          world_zone_id: @woodhaven,
          level: 7,
          class: 7,
          faction_id: 167,
          name: character.name
        ]
      )

    progress = await_packet(:server_path_episode_progress, 10_000)
    missions = episode_missions(progress)
    assert %{completed: 0, state: state} = missions[@hunt_mission]
    # Not started: the client offers the start only while state bit 30 is clear.
    assert (state >>> 30 &&& 1) == 0
    _ = collect_packets(500)

    {x, y, z} = @report_position

    leona =
      spawn_at(zone, @leona, {x + 2.6, y, z - 1.3}, %{
        entity_type: @simple,
        faction1: @exile_faction
      })

    Instance.activate_unit(zone, guid, leona)

    clue_messages =
      collect_packets_for(5_000)
      |> Enum.filter(fn {op, _} ->
        op in [
          :server_path_explorer_scavenger_hunt_clue_add_unit_list,
          :server_path_explorer_scavenger_hunt_clue_add_world_location
        ]
      end)

    assert length(clue_messages) == 3
  end

  # The client keeps a unit's activation only while it does not read the unit as hostile to the
  # player and the unit is out of combat (`0x14047a060`: entry 0x22 of the table at 0x140c48150
  # has neither its in-combat nor its hostile byte set), so the real spawn must reach the client
  # as Exile (Faction2 171; 167 -> 171 is level 10, Faction2Relationship 771) and idle.
  test "the real Leona in Woodhaven is an idle Simple unit of the Exile faction" do
    zone = start_zone(world_id: 51, instance_id: 810_000 + System.unique_integer([:positive]))

    assert [leona] = creatures_of(zone, @leona, @report_position, 20.0)
    assert leona.spawn_def.entity_type == @simple
    assert ServerEntityCreate.creature_factions(leona) == {@exile_faction, @exile_faction}
    assert leona.ai.state == :idle
  end
end
