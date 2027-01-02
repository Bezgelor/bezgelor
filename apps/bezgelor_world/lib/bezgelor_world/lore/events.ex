defmodule BezgelorWorld.Lore.Events do
  @moduledoc """
  What lore and exploration do with a published event or an admin command
  (pure; `BezgelorWorld.Progress.Engine` calls it for every event and command
  and carries out the effects it returns).

  The state is the engine's `lore`:

      %{datacubes: Datacubes.t(), archive: Archive.t(), zone_map: ZoneMap.t(), tutorials: MapSet.t()}

  ## Events

      {:activate, creature_id, checklist_idx, mode}   the player used an object (mode :cast | :plain)
      {:position, {x, y, z}}                          the player moved (throttled by the zone)
      {:zone_entered, zone_ids, world_id}             a zone and its parents
      {:quest_complete, quest_id}                     opens archive entries (rule 2)
      {:path_mission_done, mission_id}                opens archive entries (rule 1)
      {:achievement_completed, achievement_id}        opens archive entries (rule 0)

  `handle/3` returns `{state, effects, follow_ups}`; the follow-ups are events
  for the engine to handle next (`{:title_grant, id}`, `{:map_complete, zone}`,
  `{:datacube_unlocked, change}`).

  ## Commands

      {:grant_datacube, :datacube | :volume, id}      {:revoke_datacube, kind, id}
      {:unlock_archive_entry, entry_id}               {:revoke_archive_article, article_id}
      {:view_archive_article, article_id}             (the client's own request)
      {:reveal_map, map_zone_id}                      {:hide_map, map_zone_id | :all}
      {:send_tutorial, id}   (forced: ignores what was sent)   {:reset_tutorials, id | :all}

  Effects (carried out by `BezgelorWorld.Progress.Effects`):
  `{:save_datacube, kind, id, progress}`, `{:delete_datacube, kind, id}`,
  `{:save_archive, article, unlocked, viewed}`, `{:delete_archive, article}`,
  `{:save_hex_groups, map_zone, ids}`, `{:delete_hex_groups, map_zone | :all}`,
  `{:save_tutorial, id}`, `{:delete_tutorials, id | :all}`, plus `{:send, packet}`,
  `{:log, level, text}` and `{:telemetry, ...}`. `{:zone_map_complete, map_zone}` tells the
  player's zone that a zone map is fully revealed: when it becomes so, and again at each zone
  entry into a zone of that map (the path missions that are a zone map, an Explorer's
  cartography, complete then: `BezgelorWorld.Zone.PathHooks.map_completed/4`).
  `{:zone_map_revealed, map_zone, groups}` tells it at the same moments how many hex groups of a
  map that is not complete yet are revealed (`BezgelorWorld.Zone.PathHooks.map_revealed/5`).
  """

  alias BezgelorWorld.Lore.{Archive, Datacubes, Tutorials, ZoneMap}

  @type state :: map()

  @doc "A fresh lore state from what the store loaded."
  @spec new(map()) :: map()
  def new(loaded) do
    %{
      datacubes: Datacubes.new(Map.get(loaded, :datacubes, [])),
      archive: Archive.new(Map.get(loaded, :archive, [])),
      zone_map: ZoneMap.new(Map.get(loaded, :hex_groups, %{})),
      tutorials: MapSet.new(Map.get(loaded, :tutorials, []))
    }
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @spec handle(map(), tuple(), DateTime.t()) :: {map(), [tuple()], [tuple()]}
  def handle(state, {:activate, creature_id, checklist_idx, mode}, _now) do
    case Datacubes.pickup(state.lore.datacubes, creature_id, checklist_idx, mode) do
      {:ok, datacubes, changes} ->
        state = put_in(state.lore.datacubes, datacubes)

        {state, Enum.flat_map(changes, &pickup_effects(state, &1, creature_id)),
         for(c <- changes, do: {:datacube_unlocked, c})}

      :unchanged ->
        {state,
         [{:log, :debug, "[Lore] #{state.name}: creature #{creature_id} adds nothing new"}], []}

      {:error, :not_a_datacube} ->
        {state, [], []}

      {:error, :unknown_datacube} ->
        {state,
         [
           {:log, :warning,
            "[Lore] #{state.name}: creature #{creature_id} names a datacube that is not in the Datacube table; ignored"}
         ], []}
    end
  end

  def handle(state, {:position, position}, _now) do
    case ZoneMap.map_zone_for(state.character[:world_zone_id], state.character[:world_id]) do
      nil ->
        {state, [], []}

      map_zone ->
        case ZoneMap.explore(state.lore.zone_map, map_zone, position) do
          {_, []} ->
            {state, [], []}

          {zone_map, fresh} ->
            state = put_in(state.lore.zone_map, zone_map)
            map_effects(state, map_zone, fresh)
        end
    end
  end

  def handle(state, {:zone_entered, zone_ids, world_id}, _now) do
    level = state.character[:level] || 1
    maps = known_maps(state, zone_ids, world_id)

    case Tutorials.zone_due(zone_ids, state.character[:faction_id], level, state.lore.tutorials) do
      [] ->
        {state, maps, []}

      due ->
        state = update_in(state.lore.tutorials, &MapSet.union(&1, MapSet.new(due)))
        {state, Enum.flat_map(due, &tutorial_effects(state, &1, :zone)) ++ maps, []}
    end
  end

  def handle(state, {:quest_complete, id}, _now), do: archive_rule(state, :quest, id)
  def handle(state, {:path_mission_done, id}, _now), do: archive_rule(state, :path_mission, id)
  def handle(state, {:achievement_completed, id}, _now), do: archive_rule(state, :achievement, id)
  def handle(state, _event, _now), do: {state, [], []}

  defp archive_rule(state, kind, id) do
    {archive, changes} = Archive.on_event(state.lore.archive, kind, id)
    state = put_in(state.lore.archive, archive)
    archive_changes(state, changes, {kind, id})
  end

  defp archive_changes(state, [], _cause), do: {state, [], []}

  defp archive_changes(state, changes, cause) do
    effects =
      Enum.flat_map(changes, fn c ->
        [
          {:save_archive, c.article_id, c.unlocked, c.viewed}
        ] ++
          if(Archive.send_to_client?(),
            do: [{:send, Archive.update_packet(c.article_id, c)}],
            else: []
          ) ++
          [
            {:log, :info,
             "[Lore] #{state.name}: Galactic Archive article #{c.article_id} entries #{inspect(c.new_entries)} unlocked (#{inspect(cause)})" <>
               if(c.article_complete?, do: ", article complete", else: "")},
            {:telemetry, [:bezgelor, :lore, :archive_entry], %{count: length(c.new_entries)},
             %{character_id: state.character_id, article_id: c.article_id}}
          ]
      end)

    {state, effects, for(c <- changes, t <- c.titles, do: {:title_grant, t})}
  end

  defp pickup_effects(state, change, creature_id) do
    what = if change.kind == :datacube, do: "datacube", else: "journal volume"

    [
      {:save_datacube, Datacubes.stored_kind(change.kind), change.id, change.progress},
      {:send, Datacubes.update_packet(change)},
      {:log, :info,
       "[Lore] #{state.name} found #{what} #{change.id} (progress #{change.progress}#{if change.complete?, do: ", complete", else: ""}) from creature #{creature_id}"},
      {:telemetry, [:bezgelor, :lore, :datacube], %{count: 1},
       %{
         character_id: state.character_id,
         kind: change.kind,
         datacube_id: change.id,
         complete: change.complete?
       }}
    ]
  end

  # The zone maps of the zone entered and its parents that the player has revealed: the zone hears
  # of each again. A complete one (`{:zone_map_complete, id}`) credits a path mission that opened
  # after its map was done (an Explorer's cartography in an episode that was not current then). Not a
  # `{:map_complete, id}` follow-up: achievements counted the map when it was completed.
  defp known_maps(state, zone_ids, world_id) do
    for map_zone <- zone_ids |> Enum.map(&ZoneMap.map_zone_for(&1, world_id)) |> Enum.uniq(),
        is_map_key(state.lore.zone_map, map_zone),
        do: map_news(state, map_zone)
  end

  defp map_news(state, map_zone) do
    if ZoneMap.complete?(state.lore.zone_map, map_zone),
      do: {:zone_map_complete, map_zone},
      else: {:zone_map_revealed, map_zone, MapSet.size(state.lore.zone_map[map_zone])}
  end

  defp map_effects(state, map_zone, fresh) do
    complete? = ZoneMap.complete?(state.lore.zone_map, map_zone)

    effects = [
      {:save_hex_groups, map_zone, fresh},
      {:send, ZoneMap.packet(state.lore.zone_map, map_zone)},
      {:log, :debug,
       "[Lore] #{state.name} revealed hex groups #{inspect(fresh)} of zone map #{map_zone} (#{ZoneMap.percent(state.lore.zone_map, map_zone)}%)"},
      {:telemetry, [:bezgelor, :lore, :map_revealed], %{groups: length(fresh)},
       %{character_id: state.character_id, map_zone_id: map_zone}},
      # After the map itself: the client counts a cartography mission from it.
      map_news(state, map_zone)
    ]

    if complete? do
      {state,
       effects ++
         [
           {:log, :info, "[Lore] #{state.name} revealed the whole map of zone #{map_zone}"},
           {:telemetry, [:bezgelor, :zone, :map_completed], %{count: 1},
            %{character_id: state.character_id, map_zone_id: map_zone}}
         ], [{:map_complete, map_zone}]}
    else
      {state, effects, []}
    end
  end

  defp tutorial_effects(state, id, why) do
    [
      {:send, Tutorials.packet(id)},
      {:save_tutorial, id},
      {:log, :info, "[Tutorial] #{state.name}: sent tutorial #{id} (#{why})"},
      {:telemetry, [:bezgelor, :tutorial, :sent], %{count: 1},
       %{character_id: state.character_id, tutorial_id: id, why: why}}
    ]
  end

  # ---------------------------------------------------------------------------
  # Commands
  # ---------------------------------------------------------------------------

  @commands [
    :grant_datacube,
    :revoke_datacube,
    :unlock_archive_entry,
    :revoke_archive_article,
    :view_archive_article,
    :reveal_map,
    :hide_map,
    :send_tutorial,
    :reset_tutorials
  ]

  @doc "Is this one of the lore commands?"
  @spec command?(tuple()) :: boolean()
  def command?(command), do: elem(command, 0) in @commands

  @doc "Run a lore command: `{state, result, effects, follow_ups}`."
  @spec command(map(), tuple(), DateTime.t()) ::
          {map(), :ok | {:error, term()}, [tuple()], [tuple()]}
  def command(state, {:grant_datacube, kind, id}, _now) do
    case Datacubes.grant(state.lore.datacubes, kind, id) do
      {:ok, datacubes, change} ->
        state = put_in(state.lore.datacubes, datacubes)
        {state, :ok, pickup_effects(state, change, nil), [{:datacube_unlocked, change}]}

      :unchanged ->
        {state, :ok, [], []}

      {:error, reason} ->
        {state, {:error, reason}, [], []}
    end
  end

  def command(state, {:revoke_datacube, kind, id}, _now) do
    case Datacubes.revoke(state.lore.datacubes, kind, id) do
      {:ok, datacubes} ->
        state = put_in(state.lore.datacubes, datacubes)

        # The client has no "forget one": the whole set is sent again.
        {state, :ok,
         [
           {:delete_datacube, Datacubes.stored_kind(kind), id},
           {:send, Datacubes.list_packet(datacubes)},
           {:log, :info, "[Lore] #{state.name}: #{kind} #{id} revoked"}
         ], []}

      {:error, reason} ->
        {state, {:error, reason}, [], []}
    end
  end

  def command(state, {:unlock_archive_entry, entry_id}, _now) do
    case BezgelorData.Lore.article_of_entry(entry_id) do
      nil ->
        {state, {:error, :unknown_entry}, [], []}

      _ ->
        {archive, changes} = Archive.unlock(state.lore.archive, [entry_id])
        state = put_in(state.lore.archive, archive)
        {state, effects, ups} = archive_changes(state, changes, :admin)
        {state, :ok, effects, ups}
    end
  end

  def command(state, {:revoke_archive_article, article_id}, _now) do
    case Archive.revoke(state.lore.archive, article_id) do
      {:ok, archive} ->
        state = put_in(state.lore.archive, archive)

        # Flags back to zero: the client refreshes its archive.
        {state, :ok,
         [
           {:delete_archive, article_id},
           {:send, Archive.update_packet(article_id, %{unlocked: 0, viewed: 0})},
           {:log, :info, "[Lore] #{state.name}: archive article #{article_id} revoked"}
         ], []}

      {:error, reason} ->
        {state, {:error, reason}, [], []}
    end
  end

  def command(state, {:view_archive_article, article_id}, _now) do
    case Archive.view(state.lore.archive, article_id) do
      {:ok, archive, change} ->
        state = put_in(state.lore.archive, archive)

        {state, :ok,
         [
           {:save_archive, article_id, change.unlocked, change.viewed},
           {:send, Archive.update_packet(article_id, change)},
           {:log, :debug, "[Lore] #{state.name} read archive article #{article_id}"}
         ], []}

      :unchanged ->
        {state, :ok, [], []}

      {:error, reason} ->
        {state, {:error, reason}, [], []}
    end
  end

  def command(state, {:reveal_map, map_zone_id}, _now) do
    if BezgelorData.Lore.map_zone(map_zone_id) == nil do
      {state, {:error, :unknown_map_zone}, [], []}
    else
      {zone_map, fresh} = ZoneMap.reveal_all(state.lore.zone_map, map_zone_id)
      state = put_in(state.lore.zone_map, zone_map)

      case fresh do
        [] ->
          {state, :ok, [], []}

        _ ->
          {state, effects, ups} = map_effects(state, map_zone_id, fresh)
          {state, :ok, effects, ups}
      end
    end
  end

  def command(state, {:hide_map, which}, _now) do
    {zone_map, hidden} = ZoneMap.hide(state.lore.zone_map, which)
    state = put_in(state.lore.zone_map, zone_map)

    effects =
      [
        {:delete_hex_groups, which},
        {:log, :info, "[Lore] #{state.name}: zone map #{inspect(which)} hidden"}
      ] ++
        for(zone <- hidden, do: {:send, ZoneMap.packet(%{zone => MapSet.new()}, zone)})

    {state, :ok, effects, []}
  end

  def command(state, {:send_tutorial, id}, _now) do
    if Tutorials.known?(id) do
      state = update_in(state.lore.tutorials, &MapSet.put(&1, id))
      {state, :ok, tutorial_effects(state, id, :forced), []}
    else
      {state, {:error, :unknown_tutorial}, [], []}
    end
  end

  def command(state, {:reset_tutorials, which}, _now) do
    tutorials =
      if which == :all, do: MapSet.new(), else: MapSet.delete(state.lore.tutorials, which)

    state = put_in(state.lore.tutorials, tutorials)

    {state, :ok,
     [
       {:delete_tutorials, which},
       {:log, :info, "[Tutorial] #{state.name}: sent tutorials reset (#{inspect(which)})"}
     ], []}
  end
end
