defmodule BezgelorWorld.TeleportShortcuts do
  @moduledoc """
  `/c tp npc`, `/c tp quest`, `/c tp next` and `/c tp challenge`: short ways to a test spot, so a tester does not have to dig
  coordinates out of the spawn data (the chat handler runs them behind the same permission as the other
  teleport commands, `BezgelorWorld.Handler.ClientChatHandler`).

    * `npc <name or creature id>` - the creature's spawn nearest to the player, in the player's world first.
      The creature spawns are the captured ones (`creature_spawns.json`) and the designed ones
      (`BezgelorWorld.DesignedSpawns`). A name is a case-insensitive substring of the creature's name; an id
      is exact. Several different names match: a numbered list (at most 8), and `npc <number>` picks one.
    * `quest <quest id or title words>` - the quest's giver, from the same Creature2 quest lists the server
      uses to decide who offers a quest (`BezgelorWorld.Quest.Relations`), the designed spawns included (a
      spawn designed for another quest only when the giver has no other). A quest no creature gives (an item or a communicator call starts it) is said so, and the player goes to
      the first place its objectives or its receiver name instead.
    * `next [quest id or title words]` - the next step of that quest, or with none of the tracked quest (else
      the first active one): the map marker of its first
      unfinished objective (`worldLocationsIdIndicator`, then the QuestDirection places), else the nearest
      spawn of the objective's target (`BezgelorWorld.Quest.ObjectiveRules.matches?/3`); an escort or a watch
      where its unit's route starts (a watch: ends), a ride at its quest vehicle (`BezgelorWorld.Escorts`); a
      finished quest goes to its receiver.

    * `challenge <challenge id or title words>` - the challenge's map marker (`worldLocation2IdIndicator`,
      where the client shows it), else its start location, else the first place of its zone's marker list;
      the title words are searched as a quest's. Most challenges unlock when their area is entered and start
      from the challenge log, so this is the way to a challenge's objects (Pilfering Pearls: the clams).

  The player lands 2 units in front of the spawn, facing it. A list is kept per connection in the session
  (`:tp_offered`) for five minutes.

  `run/3` is pure over the session and the static data: it returns `{:go, location, text, session}` (a
  location for `BezgelorProtocol.Teleport.teleport_to/2` and the reply) or `{:say, lines, session}`.

  The lookup tables (quest and challenge titles, the creature index, the spawn index) are built once per
  node and read from `:persistent_term`, which copies nothing into the reader (`built_once/3`). Each is
  put exactly once and never rewritten or erased at runtime: a put or an erase makes the runtime scan
  every process's heap, a stutter of its own on a busy node. The static spawns do not change while the
  node runs; a table that must change at runtime (spawns added or moved live) belongs in an ETS table
  instead.
  """

  import Bitwise

  alias BezgelorData.{Names, Store}
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.{Challenge, DesignedSpawns, Escorts}
  alias BezgelorWorld.PlayerCommands

  alias BezgelorWorld.Quest.{
    Communicator,
    Info,
    ObjectiveRules,
    QuestLog,
    Relations,
    ZoneAbilities
  }

  alias BezgelorWorld.Tradeskills.WorkOrders
  alias BezgelorWorld.Why.Hidden
  alias BezgelorWorld.Zone.{Instance, SingleUnits}

  @key :tp_offered
  @list_max 8
  @offer_ttl_ms 300_000
  @front 2.0
  @tracked 0x02

  @quest_command "/c tp quest"
  @next_command "/c tp next"
  @challenge_command "/c tp challenge"

  @usage "Usage: /c tp npc <name or creature id> | /c tp quest <quest id or title words> | /c tp next [quest id or title words] | " <>
           "/c tp challenge <challenge id or title words>"

  @type location :: map()
  @type result :: {:go, location(), String.t(), map()} | {:say, [String.t()], map()}

  @doc "The usage line."
  @spec usage() :: String.t()
  def usage, do: @usage

  @doc """
  Run the form `args` (the words after `/c tp`) for the player whose connection session is `session`.
  `opts` (tests): `:snapshot` (replaces the zone call of `next`: `{:ok, snap}` or `{:error, _}`), `:now`
  (monotonic milliseconds).
  """
  @spec run([String.t()], map(), keyword()) :: result()
  def run(args, session, opts \\ [])
  def run(["npc" | words], session, opts), do: npc(Enum.join(words, " "), session, opts)
  def run(["quest" | words], session, opts), do: quest(Enum.join(words, " "), session, opts)
  def run(["next"], session, opts), do: next(session, opts, nil)

  def run(["challenge" | words], session, opts),
    do: challenge(Enum.join(words, " "), session, opts)

  def run(["next" | words], session, opts) do
    case resolve_quest(Enum.join(words, " "), session, Keyword.put(opts, :command, @next_command)) do
      {:ok, quest_id, session} -> next(session, opts, quest_id)
      {:say, lines, session} -> {:say, lines, session}
    end
  end

  def run(_args, session, _opts), do: {:say, [@usage], session}

  # -- by id (the Field Kit and BezgelorWorld.QuestSetup) ------------------------------------

  @doc "Where `/c tp quest <quest_id>` goes: the same result as `run/3`, for a quest id."
  @spec to_quest(non_neg_integer(), map()) :: result()
  def to_quest(quest_id, session) do
    case Info.get(quest_id) do
      {:ok, _} -> go_quest(quest_id, session)
      :error -> {:say, ["No quest has the id #{quest_id}."], session}
    end
  end

  @doc "Where `/c tp next [quest_id]` goes (nil: the tracked quest, else the first active one)."
  @spec to_next(non_neg_integer() | nil, map(), keyword()) :: result()
  def to_next(quest_id, session, opts \\ []), do: next(session, opts, quest_id)

  @doc "Where `/c tp npc <creature_id>` goes."
  @spec to_npc(non_neg_integer(), map(), keyword()) :: result()
  def to_npc(creature_id, session, opts \\ []) when is_integer(creature_id),
    do: search_npc(Integer.to_string(creature_id), session, opts)

  # -- challenge ---------------------------------------------------------------------------

  defp challenge("", session, _opts),
    do: {:say, ["Usage: /c tp challenge <challenge id or title words>"], session}

  defp challenge(query, session, opts) do
    opts = Keyword.put(opts, :command, @challenge_command)

    case pick(query, :challenge, session, opts) do
      {:ok, {:challenge, id}} -> go_challenge(id, session)
      :none -> search_challenge(query, session, opts)
    end
  end

  defp search_challenge(query, session, opts) do
    case Integer.parse(query) do
      {id, ""} ->
        if Challenge.info(id) == nil,
          do: {:say, ["No challenge has the id #{id}."], session},
          else: go_challenge(id, session)

      _ ->
        words = query |> String.downcase() |> String.split()
        needle = Enum.join(words, " ")

        matches =
          challenge_titles()
          |> Enum.filter(fn {_id, lower, _title} ->
            Enum.all?(words, &String.contains?(lower, &1))
          end)
          |> Enum.sort_by(fn {id, lower, _} -> {lower != needle, String.length(lower), id} end)

        case matches do
          [] ->
            {:say, ["No challenge title has those words in it."], session}

          [{id, _, _}] ->
            go_challenge(id, session)

          _ ->
            case Enum.filter(matches, fn {_id, lower, _} -> lower == needle end) do
              [{id, _, _}] -> go_challenge(id, session)
              _ -> list_challenges(matches, session, opts)
            end
        end
    end
  end

  defp list_challenges(matches, session, opts) do
    shown = Enum.take(matches, @list_max)

    lines =
      shown
      |> Enum.with_index(1)
      |> Enum.map(fn {{id, _, title}, i} -> "#{i}. #{title} (challenge #{id})" end)

    more = length(matches) - length(shown)
    footer = if more > 0, do: ["(#{more} more; be more specific)"], else: []

    {:say, ["Several challenges match. Type #{@challenge_command} <number>:" | lines] ++ footer,
     offer(session, :challenge, Enum.map(shown, fn {id, _, _} -> {:challenge, id} end), opts)}
  end

  # The map marker the client shows for the challenge, else where it starts.
  defp go_challenge(challenge_id, session) do
    case Challenge.info(challenge_id) do
      nil ->
        {:say, ["No challenge has the id #{challenge_id}."], session}

      info ->
        title = challenge_title(info) || "challenge #{challenge_id}"

        case marker_place(
               Enum.filter([info.indicator, info.start_location], &(&1 > 0)),
               me(session)
             ) do
          {:ok, location} ->
            {:go, location,
             "To the marker of '#{title}' (challenge #{challenge_id}), #{place(location.world_id, location.zone_id)}",
             forget(session)}

          :none ->
            {:say,
             [
               "'#{title}' (challenge #{challenge_id}) has no map marker or start place I know of."
             ], session}
        end
    end
  end

  defp challenge_title(info) do
    case Names.text(info.name_text_id) do
      title when is_binary(title) and title != "" -> String.trim(title)
      _ -> nil
    end
  end

  # [{challenge id, lowercase title, title}], read once.
  defp challenge_titles do
    built_once(:challenge_titles, [], fn ->
      for c <- Store.list(:challenges),
          id = Map.get(c, :id) || Map.get(c, :ID),
          is_integer(id),
          info = Challenge.info(id),
          title = challenge_title(info),
          title != nil do
        {id, String.downcase(title), title}
      end
    end)
  end

  # -- npc ---------------------------------------------------------------------------------

  defp npc("", session, _opts), do: {:say, ["Usage: /c tp npc <name or creature id>"], session}

  defp npc(query, session, opts) do
    case pick(query, :npc, session, opts) do
      {:ok, {:npc, ids, name}} -> go_npc(ids, name, session, opts)
      :none -> search_npc(query, session, opts)
    end
  end

  defp search_npc(query, session, opts) do
    me = me(session)
    needle = String.downcase(query)

    matches =
      case Integer.parse(query) do
        {id, ""} ->
          Enum.filter(creature_index(), &(&1.id == id and &1.name != ""))

        _ when byte_size(needle) >= 2 ->
          Enum.filter(creature_index(), &(&1.name != "" and String.contains?(&1.lower, needle)))

        _ ->
          []
      end

    groups = Enum.group_by(matches, & &1.lower)

    case Map.keys(groups) do
      [] ->
        {:say,
         [
           "No creature called '#{query}' has a place I know of. Try part of its name, or its creature id."
         ], session}

      [only] ->
        entry = hd(groups[only])
        go_npc(Enum.map(groups[only], & &1.id), entry.name, session, opts)

      names ->
        exact = String.downcase(query)

        if exact in names do
          go_npc(Enum.map(groups[exact], & &1.id), hd(groups[exact]).name, session, opts)
        else
          list_npcs(groups, me, session, opts)
        end
    end
  end

  defp list_npcs(groups, me, session, opts) do
    all_ids = for {_name, entries} <- groups, e <- entries, into: MapSet.new(), do: e.id
    by_creature = all_ids |> spawns_of() |> Enum.group_by(& &1.creature_id)

    rows =
      for {_lower, entries} <- groups,
          spawns = Enum.flat_map(entries, &Map.get(by_creature, &1.id, [])),
          spawns != [] do
        {spawn, distance} = nearest(spawns, me)

        %{
          name: hd(entries).name,
          ids: Enum.map(entries, & &1.id),
          spawn: spawn,
          distance: distance
        }
      end

    rows =
      Enum.sort_by(rows, fn r ->
        {r.distance == nil, r.distance || 0.0, r.spawn.world_id, r.name}
      end)

    shown = Enum.take(rows, @list_max)

    lines =
      Enum.with_index(shown, 1)
      |> Enum.map(fn {r, i} ->
        "#{i}. #{r.name} - #{place(r.spawn.world_id, r.spawn.area_id)}#{distance_text(r.distance)}"
      end)

    more = length(rows) - length(shown)
    header = "Several creatures match. Type /c tp npc <number>:"
    footer = if more > 0, do: ["(#{more} more; be more specific)"], else: []
    entries = Enum.map(shown, &{:npc, &1.ids, &1.name})

    {:say, [header | lines] ++ footer, offer(session, :npc, entries, opts)}
  end

  defp go_npc(ids, name, session, opts) do
    case spawns_of(MapSet.new(ids)) do
      [] ->
        {:say, ["#{name} has no place I know of."], session}

      spawns ->
        {spawn, _distance} = nearest(spawns, me(session))

        {:go, in_front(spawn, opts), "To #{name} (#{place(spawn.world_id, spawn.area_id)})",
         forget(session)}
    end
  end

  # -- quest -------------------------------------------------------------------------------

  defp quest("", session, _opts),
    do: {:say, ["Usage: /c tp quest <quest id or title words>"], session}

  defp quest(query, session, opts) do
    case resolve_quest(query, session, opts) do
      {:ok, id, session} -> go_quest(id, session)
      {:say, _lines, _session} = said -> said
    end
  end

  @doc """
  The quest a tester typed: a quest id, title words, or the number of an entry of the list shown last
  (`opts[:command]` names the command that list was for, "/c tp quest" by default, so a number only
  picks from the list of its own command). `{:ok, quest_id, session}`, or `{:say, lines, session}` with the
  reply: no such quest, or a numbered list of several (kept in the session). Shared with
  `BezgelorWorld.QuestShortcuts`.
  """
  @spec resolve_quest(String.t(), map(), keyword()) ::
          {:ok, non_neg_integer(), map()} | {:say, [String.t()], map()}
  def resolve_quest(query, session, opts \\ []) do
    opts = Keyword.put_new(opts, :command, @quest_command)

    case pick(query, :quest, session, opts) do
      {:ok, {:quest, id}} -> {:ok, id, session}
      :none -> search_quest(query, session, opts)
    end
  end

  defp search_quest(query, session, opts) do
    case Integer.parse(query) do
      {id, ""} ->
        case Info.get(id) do
          {:ok, _} -> {:ok, id, session}
          :error -> {:say, ["No quest has the id #{id}."], session}
        end

      _ ->
        words = query |> String.downcase() |> String.split()
        needle = Enum.join(words, " ")

        matches =
          quest_titles()
          |> Enum.filter(fn {_id, lower, _title} ->
            Enum.all?(words, &String.contains?(lower, &1))
          end)
          |> Enum.sort_by(fn {id, lower, _} -> {lower != needle, String.length(lower), id} end)

        case matches do
          [] ->
            {:say, ["No quest title has those words in it."], session}

          [{id, _, _}] ->
            {:ok, id, session}

          _ ->
            case Enum.filter(matches, fn {_id, lower, _} -> lower == needle end) do
              [{id, _, _}] -> {:ok, id, session}
              _ -> list_quests(matches, session, opts)
            end
        end
    end
  end

  defp list_quests(matches, session, opts) do
    shown = Enum.take(matches, @list_max)

    lines =
      shown
      |> Enum.with_index(1)
      |> Enum.map(fn {{id, _, title}, i} -> "#{i}. #{title} (quest #{id})" end)

    more = length(matches) - length(shown)
    footer = if more > 0, do: ["(#{more} more; be more specific)"], else: []
    command = Keyword.fetch!(opts, :command)

    {:say, ["Several quests match. Type #{command} <number>:" | lines] ++ footer,
     offer(session, :quest, Enum.map(shown, fn {id, _, _} -> {:quest, id} end), opts)}
  end

  defp go_quest(quest_id, session) do
    me = me(session)
    {:ok, info} = Info.get(quest_id)
    title = quoted(Context.quest_title(quest_id), quest_id)
    givers = Relations.givers(quest_id)

    giver_spawns =
      if givers == [], do: [], else: own_spawns(spawns_of(MapSet.new(givers)), quest_id)

    if giver_spawns != [] do
      {spawn, _} = nearest(giver_spawns, me)
      name = creature_name(spawn.creature_id)

      {:go, in_front(spawn),
       "To #{name} (#{place(spawn.world_id, spawn.area_id)}), who gives #{title}",
       forget(session)}
    else
      how = starts_how(info)

      case first_place(info, me) do
        {:ok, location, label} ->
          {:go, location, "#{title} #{how}. To #{label}", forget(session)}

        :none ->
          {:say, ["#{title} #{how}, and I do not know a place to take you."], session}
      end
    end
  end

  # A giver's spawns that stand for this quest: the captured ones and those designed for it. A spawn
  # designed for another quest (`designed_spawns.json` `quest_id`: Calidor Antevian at the hand-ins of
  # 6880 and 6881) is a way there only when the giver has no other: "Deciphering the Unknown" (6878)
  # starts with "Escort Calidor", whose route starts at his captured spawn, 260 m from the nearer
  # of those two (bez-yvb).
  defp own_spawns(spawns, quest_id) do
    case Enum.filter(spawns, &(&1.for_quest in [nil, quest_id])) do
      [] -> spawns
      own -> own
    end
  end

  defp starts_how(info) do
    items = Info.starter_items(info)

    cond do
      items != [] ->
        names = Enum.map_join(items, ", ", fn {item, _} -> Names.name(:item, item) end)
        "starts from an item (#{names})"

      Communicator.delivering(info.id) != [] or Info.communicator_received?(info) ->
        "starts from a communicator call"

      true ->
        "has no giver with a known place"
    end
  end

  # The first place a quest names: its objectives in order, then its receiver.
  defp first_place(info, me) do
    Enum.find_value(info.objectives, fn o ->
      case objective_place(o, me) do
        {:ok, location, label} -> {:ok, location, label}
        :none -> nil
      end
    end) || receiver_place(info, me)
  end

  defp receiver_place(info, me) do
    receivers = Relations.receivers(info.id)
    spawns = if receivers == [], do: [], else: spawns_of(MapSet.new(receivers))

    cond do
      spawns != [] ->
        {spawn, _} = nearest(spawns, me)

        {:ok, in_front(spawn),
         "#{creature_name(spawn.creature_id)} (#{place(spawn.world_id, spawn.area_id)})"}

      true ->
        marker =
          for key <- [:WorldLocation2IdReceiver, :worldLocation2IdReceiver],
              id = Info.field(info, key),
              id != 0,
              do: id

        case marker_place(marker, me) do
          {:ok, location} -> {:ok, location, place(location.world_id, location[:zone_id])}
          :none -> :none
        end
    end
  end

  # -- next --------------------------------------------------------------------------------

  defp next(session, opts, only) do
    snapshot = Keyword.get_lazy(opts, :snapshot, fn -> PlayerCommands.snapshot(session) end)

    case snapshot do
      {:ok, snap} -> next_from(snap, session, only, opts)
      {:error, _} -> {:say, ["You can only use /c tp next in the world."], session}
    end
  end

  defp next_from(snap, session, only, opts) do
    me = %{
      world_id: snap.world_id,
      instance_id: session[:instance_id],
      position: snap.position
    }

    {tracked, rest} =
      snap.log
      |> QuestLog.active()
      |> Enum.filter(&(only == nil or &1.id == only))
      |> Enum.sort_by(& &1.id)
      |> Enum.split_with(&((&1.flags &&& @tracked) != 0))

    candidates = tracked ++ rest

    cond do
      candidates == [] and only != nil ->
        title = quoted(Context.quest_title(only), only)

        {:say, ["You do not have #{title} in progress. /c quest add #{only} gives it to you."],
         session}

      candidates == [] ->
        {:say, ["You have no quest to follow."], session}

      found = Enum.find_value(candidates, &next_step(&1, snap, me, opts)) ->
        {location, text} = found
        {:go, location, text, forget(session)}

      true ->
        quest = hd(candidates)

        {:say,
         [
           "I do not know a place for the next step of #{quoted(Context.quest_title(quest.id), quest.id)}."
         ], session}
    end
  end

  defp next_step(quest, snap, me, opts) do
    with {:ok, info} <- Info.get(quest.id) do
      title = quoted(Context.quest_title(quest.id), quest.id)

      if quest.state == 2 do
        hand_in(info, title, me)
      else
        indexed = Enum.with_index(info.objectives)

        open =
          Enum.filter(indexed, fn {_o, i} -> QuestLog.objective_active?(snap.log, quest.id, i) end)

        # Required objectives before optional and hidden ones.
        ordered = Enum.sort_by(open, fn {o, i} -> {Info.optional?(o) or Info.hidden?(o), i} end)

        Enum.find_value(ordered, fn {o, _i} ->
          case objective_place(o, me, opts) do
            {:ok, location, label} ->
              {location, "To #{label} for #{title}: #{objective_text(o, quest)}"}

            :none ->
              nil
          end
        end) || if(open == [], do: hand_in(info, title, me))
      end
    else
      _ -> nil
    end
  end

  defp hand_in(info, title, me) do
    case receiver_place(info, me) do
      {:ok, location, label} -> {location, "To #{label}, to hand in #{title}"}
      :none -> nil
    end
  end

  # The objective's text without the client's markup: `<text ...>Place</text>` keeps "Place",
  # `$(vitem=144)` becomes the quest item's name, and the names `Why.Hidden.plain/1` knows are filled in.
  defp objective_text(o, quest) do
    case Context.objective_text(WorkOrders.shown_row(o, quest)) do
      nil ->
        "the next step"

      text ->
        text
        |> then(
          &Regex.replace(~r/\$\(vitem=(\d+)\)/, &1, fn _, id ->
            virtual_item_name(String.to_integer(id))
          end)
        )
        |> Hidden.plain()
        |> String.replace(~r/<[^>]*>/, "")
    end
  end

  defp virtual_item_name(id) do
    with {:ok, row} <- Store.get(:virtual_items, id),
         name when is_binary(name) <- Names.text(Map.get(row, :localizedTextIdName)) do
      name
    else
      _ -> "items"
    end
  end

  # -- places ------------------------------------------------------------------------------

  # {:ok, location, label} for an objective: its map markers, then the QuestDirection places, then the
  # nearest spawn of its target.
  defp objective_place(objective, me, opts \\ []) do
    case route_place(objective, me) do
      :none -> marker_or_target_place(objective, me, opts)
      found -> found
    end
  end

  # An escort or a watch (BezgelorWorld.Escorts) starts where its unit's route starts (a watch: where
  # it ends), within `Escorts.start_range/0` (`watch_range/0`) of it, not at the objective's marker,
  # which is where the escort ends ("Escort Calidor", 12598: the excavation site, 250 m from where he
  # sets off). A ride starts at its quest vehicle (`Escorts.ride_vehicle/1`).
  defp route_place(%{id: id}, me) when is_integer(id) do
    case Escorts.route(id) do
      {:ok, route} ->
        {:ok, route_start(route),
         "where #{creature_name(route.creature_id)}'s #{route.kind} starts (#{place(route.world_id, nil)})"}

      :error ->
        with vehicle when is_integer(vehicle) <- Escorts.ride_vehicle(id),
             [_ | _] = spawns <- ride_spawns(vehicle) do
          {spawn, _} = nearest(spawns, me)

          {:ok, in_front(spawn),
           "#{creature_name(vehicle)} (#{place(spawn.world_id, spawn.area_id)})"}
        else
          _ -> :none
        end
    end
  end

  defp route_place(_objective, _me), do: :none

  # Where a ride is boarded: the spawns of its vehicle, or of the unit it is boarded from when the
  # vehicle itself has none (the `boarded_from` field of `Store.get_vehicle_route/1`: Lukov's Speeder
  # 33812, which has no spawn, is boarded by using its twin 32821, whose spawn it takes;
  # `tools/vehicle_routes/generate.py`). One that its rider calls (`called_again`: the Greenbough Guardian 31734) comes
  # to the start of its route.
  defp ride_spawns(vehicle) do
    case spawns_of(MapSet.new([vehicle])) do
      [_ | _] = spawns ->
        spawns

      [] ->
        case Store.get_vehicle_route(vehicle) do
          {:ok, %{boarded_from: twin}} when is_integer(twin) and twin != vehicle ->
            spawns_of(MapSet.new([twin]))

          {:ok, %{called_again: _, world_id: world_id, at: at}} ->
            [spawn(world_id, %{creature_id: vehicle, position: at, rotation: nil})]

          _ ->
            []
        end
    end
  end

  # Behind an escort's first point, facing along the route; a watch's last point, facing back along it.
  defp route_start(%{kind: kind, points: points, world_id: world_id}) do
    [{x, y, z} = at, {nx, _, nz} | _] = if kind == :watch, do: Enum.reverse(points), else: points
    {dx, dz} = {nx - x, nz - z}
    len = max(:math.sqrt(dx * dx + dz * dz), 0.001)
    {ux, uz} = {dx / len, dz / len}
    position = if kind == :watch, do: at, else: {x - ux * @front, y, z - uz * @front}

    %{
      world_id: world_id,
      zone_id: nil,
      position: position,
      rotation: {normalise(:math.atan2(-ux, -uz)), 0.0, 0.0}
    }
  end

  defp marker_or_target_place(objective, me, opts) do
    markers =
      Map.get(objective, :travel_locations) ||
        Map.get(objective, :locations, []) ++ Map.get(objective, :direction, [])

    case marker_place(markers, me) do
      {:ok, location} ->
        {radius, location} = Map.pop(location, :radius)
        location = settle_marker(location, radius, objective, me, opts)
        {:ok, location, place(location.world_id, location[:zone_id])}

      :none ->
        ids = objective_creatures(objective)
        spawns = if ids == [], do: [], else: spawns_of(MapSet.new(ids))

        if spawns == [] do
          :none
        else
          {spawn, _} = nearest(spawns, me)

          {:ok, in_front(spawn),
           "#{creature_name(spawn.creature_id)} (#{place(spawn.world_id, spawn.area_id)})"}
        end
    end
  end

  # The marker (WorldLocation2) nearest to the player in the player's world, else the first one.
  defp marker_place(ids, me) do
    locations =
      for id <- ids,
          {:ok, location} <- [Teleport.world_location(id)],
          do: Map.put(location, :radius, marker_radius(id))

    here = Enum.filter(locations, &(&1.world_id == me[:world_id]))

    case here do
      [_ | _] -> {:ok, Enum.min_by(here, &(distance(me[:position], &1.position) || 0.0))}
      [] -> if locations == [], do: :none, else: {:ok, hd(locations)}
    end
  end

  defp marker_radius(id) do
    case Store.get_world_location(id) do
      {:ok, %{radius: r}} when is_number(r) -> r
      _ -> 0.0
    end
  end

  # A quest-area marker is the centre of an area (WorldLocation2 radius), and its height need not be
  # the ground's: "Xenophobia" (8040 / 7896) marks a 300 m area 6 and 11 m under the terrain, 170 m
  # from the units it names. A marker more than @max_raise under the terrain, or more than @far_above
  # over it, is not a place to stand: the player lands beside the objective's nearest unit inside the
  # marker's radius and within @area_height of its height (a unit on another level is not the
  # marker's). With none, a marker at most @buried under the terrain lands on the terrain; a deeper one
  # is an interior (a cave, a dungeon under the map) and a high one a structure, and both stay as they
  # are. A marker from 3 m under to 15 m over the terrain is kept, raised onto the terrain when it is under it. `opts[:ground]` as for `on_ground/2`.
  @max_raise 3.0
  @far_above 15.0
  @buried 30.0
  @area_height 100.0

  defp settle_marker(
         %{position: {x, y, z}, world_id: world_id} = location,
         radius,
         objective,
         me,
         opts
       ) do
    ground = Keyword.get(opts, :ground, &BezgelorData.Terrain.height_at/3)

    case ground.(world_id, x, z) do
      h when is_number(h) and (h - y > @max_raise or y - h > @far_above) ->
        case unit_in_area(objective, location, radius, me) do
          nil when h - y <= @buried and h > y -> %{location | position: {x, h * 1.0, z}}
          nil -> location
          spawn -> in_front(spawn, opts)
        end

      _ ->
        # (a marker up to 3 m under the terrain is raised onto it, as a spawn is)
        on_ground(location, opts)
    end
  end

  defp unit_in_area(objective, %{world_id: world_id, position: {x, y, z}}, radius, me) do
    ids = objective_creatures(objective)

    if ids == [] or not is_number(radius) do
      nil
    else
      ids
      |> MapSet.new()
      |> spawns_of()
      |> standing(me)
      |> Enum.filter(fn %{position: {sx, sy, sz}} = s ->
        s.world_id == world_id and abs(sy - y) <= @area_height and
          :math.sqrt(:math.pow(sx - x, 2) + :math.pow(sz - z, 2)) <= radius
      end)
      |> Enum.min_by(
        fn %{position: {sx, _, sz}} = s ->
          {:math.sqrt(:math.pow(sx - x, 2) + :math.pow(sz - z, 2)), s.creature_id}
        end,
        fn -> nil end
      )
    end
  end

  @doc """
  The creatures (with a spawn, captured or designed) whose kill, activation or interaction
  advances `objective` (`BezgelorWorld.Quest.ObjectiveRules.matches?/3`), without those its quest
  ability refuses as already friendly (`BezgelorWorld.Quest.ZoneAbilities.friendly_spent?/1`). For a step
  done by a pad's launch: the pads of `BezgelorWorld.Quest.ObjectiveRules.launch_pads/1`. Also
  read by `/c why quest` (`BezgelorWorld.Why.Objective`).
  """
  @spec objective_creatures(map()) :: [non_neg_integer()]
  def objective_creatures(objective) do
    with true <- BezgelorWorld.Script.Registry.owned_objective?(Map.get(objective, :id)),
         spell4_id when is_integer(spell4_id) <-
           BezgelorWorld.Quest.ZoneAbilities.spell_for(objective.id),
         [_ | _] = targets <- BezgelorWorld.Quest.ZoneAbilities.targets(spell4_id) do
      # A step its script does (no event counts for it): the units its quest ability is cast at.
      targets
    else
      _ ->
        case ObjectiveRules.launch_pads(objective) do
          [] -> matching_creatures(objective)
          pads -> pads
        end
    end
  end

  defp matching_creatures(objective) do
    spell4_id = ZoneAbilities.spell_for(Map.get(objective, :id))
    friendly_done? = spell4_id != nil and ZoneAbilities.friendly_spent?(spell4_id)

    for %{id: id} <- creature_index(),
        Enum.any?([:kill, :activate, :interact], fn kind ->
          ObjectiveRules.matches?(objective, {kind, id}, MapSet.new(Relations.target_groups(id)))
        end),
        not (friendly_done? and friendly?(id)),
        do: id
  end

  # Friendly to the players of either faction: Rowsdower Roundup refuses it (`ZoneAbilities.friendly_spent?/1`).
  defp friendly?(creature_id) do
    creature = %{
      faction: BezgelorWorld.CreatureProperties.faction(creature_id),
      creature_id: creature_id
    }

    Enum.all?([166, 167], &BezgelorWorld.Faction.at_peace?(&1, %{}, creature))
  end

  # Two units in front of the spawn, turned to face it. Forward is (-sin yaw, -cos yaw).
  defp in_front(spawn, opts \\ []) do
    {x, y, z} = spawn.position
    yaw = spawn.yaw

    location = %{
      world_id: spawn.world_id,
      zone_id: if(spawn.area_id > 0, do: spawn.area_id),
      position: {x - :math.sin(yaw) * @front, y, z - :math.cos(yaw) * @front},
      rotation: {normalise(yaw + :math.pi()), 0.0, 0.0}
    }

    on_ground(location, opts)
  end

  # An object can sit slightly below the ground (Vitalium Crystal, 15888), and the landing spot
  # keeps its height: the player would stand under the world. A spawn up to @max_raise below the
  # terrain is raised onto it; one further down is really underground (a cave, an interior under the
  # heightmap) and stays where it is. Never lower than the spawn. `opts[:ground]` is
  # `(world_id, x, z -> height | nil)`, the terrain by default.
  defp on_ground(%{position: {x, y, z}, world_id: world_id} = location, opts) do
    ground = Keyword.get(opts, :ground, &BezgelorData.Terrain.height_at/3)

    case ground.(world_id, x, z) do
      h when is_number(h) and h > y and h - y <= @max_raise ->
        %{location | position: {x, h * 1.0, z}}

      _ ->
        location
    end
  end

  defp normalise(angle),
    do: angle - 2 * :math.pi() * Float.floor((angle + :math.pi()) / (2 * :math.pi()))

  # Where a zone is, for the reply: its top-level zone and the zone itself, "Celestion, Fortune's Loss".
  defp place(world_id, zone_id) do
    case zone_chain(zone_id, 0) do
      [] ->
        world_label(world_id)

      chain ->
        Enum.join(Enum.uniq([hd(chain), List.last(chain)]), ", ")
    end
  end

  defp zone_chain(id, depth) when is_integer(id) and id > 0 and depth < 8 do
    with {:ok, zone} <- Store.get(:zones, id),
         name when is_binary(name) <- Names.text(Map.get(zone, :name_text_id)) do
      zone_chain(Map.get(zone, :parent_zone_id), depth + 1) ++ [name]
    else
      _ -> []
    end
  end

  defp zone_chain(_id, _depth), do: []

  defp world_label(world_id) do
    case BezgelorData.Instances.for_world(world_id) do
      %{"name" => name} -> name
      _ -> "world #{world_id}"
    end
  end

  defp distance_text(nil), do: ""
  defp distance_text(distance), do: ", #{round(distance)} m away"

  # -- spawns ------------------------------------------------------------------------------

  # Every creature that has a spawn, captured or designed: [%{id, name, lower}] (name "" when it has none).
  # Built once, in a process of its own: building reads every world's spawns (16.6 million words on
  # the full data), which in the asking player's connection passed its heap limit and dropped the
  # player (#2490). The caller reads the index from the persistent term, which copies nothing.
  defp creature_index do
    built_once(:creatures, [], &build_index/0)
  end

  defp build_index do
    captured =
      for zone <- Store.get_all_spawn_zones(), s <- standing(zone), do: s.creature_id

    designed = for {_world, defs} <- DesignedSpawns.all(), d <- defs, do: d.creature_id

    for id <- Enum.uniq(captured ++ designed) do
      name = creature_name_or_blank(id)
      %{id: id, name: name, lower: String.downcase(name)}
    end
  end

  defp creature_name_or_blank(id) do
    case BezgelorData.get_creature_with_name(id) do
      {:ok, %{name: name}} when is_binary(name) -> String.trim(name)
      _ -> ""
    end
  end

  defp creature_name(id) do
    case creature_name_or_blank(id) do
      "" -> "creature #{id}"
      name -> name
    end
  end

  # [%{creature_id, world_id, position, yaw, area_id}] of the given creature ids.
  @doc """
  Where creatures spawn: `%{creature_id => [world_id]}` (captured and designed spawns), for the
  ids given; an id with no spawn is not in the map.
  """
  @spec spawn_worlds([non_neg_integer()]) :: %{non_neg_integer() => [non_neg_integer()]}
  def spawn_worlds(ids) do
    ids
    |> MapSet.new()
    |> spawns_of()
    |> Enum.group_by(& &1.creature_id, & &1.world_id)
    |> Map.new(fn {id, worlds} -> {id, Enum.uniq(worlds)} end)
  end

  @doc "A world's name for players (`Celestion`), or `world <id>`."
  @spec world_name(non_neg_integer()) :: String.t()
  def world_name(world_id), do: world_label(world_id)

  @doc """
  Where a quest's giver, its receiver or one of its objectives is, for a map pin (the Field Kit's *Take me
  there*): `{:ok, %{world_id, zone_id, position, label}}` or `:none`. `kind` is `:giver`
  (the nearest spawn of a creature that gives it), `:receiver` (the nearest spawn of a creature that takes it
  in, else the place the quest names for it) or `{:objective, index}` (its map marker, else
  the nearest spawn of its target). Nothing moves; `me` is `%{world_id, instance_id, position}`.
  """
  @spec place_of(non_neg_integer(), :giver | :receiver | {:objective, non_neg_integer()}, map()) ::
          {:ok, map()} | :none
  def place_of(quest_id, :giver, me) do
    ids = Relations.givers(quest_id)
    spawns = if ids == [], do: [], else: spawns_of(MapSet.new(ids))

    case spawns do
      [] ->
        :none

      spawns ->
        {spawn, _} = nearest(spawns, me)

        {:ok,
         %{
           world_id: spawn.world_id,
           zone_id: if(spawn.area_id > 0, do: spawn.area_id),
           position: spawn.position,
           label: "#{creature_name(spawn.creature_id)} (#{place(spawn.world_id, spawn.area_id)})"
         }}
    end
  end

  def place_of(quest_id, :receiver, me) do
    with {:ok, info} <- Info.get(quest_id),
         {:ok, location, label} <- receiver_place(info, me) do
      {:ok, pin(location, label)}
    else
      _ -> :none
    end
  end

  def place_of(quest_id, {:objective, index}, me) do
    with {:ok, info} <- Info.get(quest_id),
         %{} = objective <- Enum.at(info.objectives, index),
         {:ok, location, label} <- objective_place(objective, me) do
      {:ok, pin(location, label)}
    else
      _ -> :none
    end
  end

  defp pin(location, label) do
    %{
      world_id: location.world_id,
      zone_id: location[:zone_id],
      position: location.position,
      label: label
    }
  end

  defp spawns_of(ids) do
    index = spawn_index()

    # In the order a list of all worlds gives them, and each world's in its own order.
    captured =
      ids
      |> Enum.flat_map(&Map.get(index, &1, []))
      |> Enum.sort_by(fn {world, n, _spawn} -> {world, n} end)
      |> Enum.map(fn {_world, _n, spawn} -> spawn end)

    designed =
      for {world_id, defs} <- DesignedSpawns.all(),
          d <- defs,
          MapSet.member?(ids, d.creature_id) do
        %{spawn(world_id, d) | for_quest: Map.get(d, :quest_id)}
      end

    captured ++ designed
  end

  # Every captured spawn, by creature id: `%{creature_id => [{world, n, spawn}]}`, `world` the
  # world's place in a list of all worlds and `n` the spawn's in its world. Built once, in a process
  # of its own, from the static spawns; read from the persistent term, which copies nothing. A
  # world's whole spawn term was copied to every reader instead, and the first reader built an
  # index from all of them: past a connection's heap limit for `/c why` in Southern Wilderrun
  # (#2490). A creature of which one stands at a time (`Zone.SingleUnits`) has only the places it can stand
  # at, marked `moves` when there are several.
  defp spawn_index do
    built_once(:spawns, %{}, &build_spawn_index/0)
  end

  defp build_spawn_index do
    Store.get_all_spawn_zones()
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {zone, world}, acc ->
      zone
      |> standing()
      |> SingleUnits.one_each(zone.world_id)
      |> Enum.flat_map(fn s ->
        case s do
          %{places: places} -> Enum.map(places, &{&1, true})
          _ -> [{s, false}]
        end
      end)
      |> Enum.with_index()
      |> Enum.reduce(acc, fn {{s, moves}, n}, acc ->
        entry = {world, n, %{spawn(zone.world_id, s) | moves: moves}}
        Map.update(acc, s.creature_id, [entry], &[entry | &1])
      end)
    end)
  end

  # The captured units of a world that this module knows the places of: its creatures, and the Platform units the
  # zone places (the Airshroom that gives Gotta Bounce).
  defp standing(zone),
    do: zone.creature_spawns ++ BezgelorWorld.Zone.Creatures.placed_platforms(zone)

  defp spawn(world_id, s) do
    yaw =
      case s.rotation do
        [yaw | _] when is_number(yaw) -> yaw * 1.0
        _ -> 0.0
      end

    %{
      creature_id: s.creature_id,
      world_id: world_id,
      position: List.to_tuple(Enum.map(s.position, &(&1 * 1.0))),
      yaw: yaw,
      area_id: Map.get(s, :area_id) || 0,
      # The quest a designed spawn was placed for (`own_spawns/2`); nil for a captured one.
      for_quest: nil,
      # Is it one of several places of a single unit (`standing/2`)?
      moves: false
    }
  end

  # The spawn nearest to the player in the player's world, else the first of the other worlds.
  # {spawn, distance or nil (another world, or the player's place is not known)}.
  defp nearest(spawns, me), do: spawns |> standing(me) |> nearest_of(me)

  # `spawns` with the places of a unit that moves about (`Zone.SingleUnits`) replaced by where the zone has
  # it now: the player's own instance, or the open world's one. A zone that has none leaves its places.
  defp standing(spawns, me) do
    spawns
    |> Enum.filter(& &1.moves)
    |> Enum.uniq_by(&{&1.world_id, &1.creature_id})
    |> Enum.reduce(spawns, fn %{world_id: world_id, creature_id: id} = place, spawns ->
      instance_id = if world_id == me[:world_id], do: me[:instance_id]

      case Instance.units_of({world_id, instance_id || 1}, id) do
        [] ->
          spawns

        units ->
          Enum.reject(spawns, &(&1.world_id == world_id and &1.creature_id == id)) ++
            for({position, yaw} <- units, do: %{place | position: position, yaw: yaw})
      end
    end)
  end

  defp nearest_of(spawns, me) do
    here = Enum.filter(spawns, &(&1.world_id == me[:world_id]))

    case {here, me[:position]} do
      {[_ | _], {_, _, _} = position} ->
        spawn = Enum.min_by(here, &distance(position, &1.position))
        {spawn, distance(position, spawn.position)}

      {[_ | _], _} ->
        {Enum.min_by(here, &{&1.creature_id, &1.position}), nil}

      {[], _} ->
        {Enum.min_by(spawns, &{&1.world_id, &1.creature_id, &1.position}), nil}
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))

  defp distance(_a, _b), do: nil

  # -- quest titles ------------------------------------------------------------------------

  # [{quest id, lowercase title, title}], read once.
  defp quest_titles do
    built_once(:titles, [], fn ->
      for q <- Store.list(:quests),
          id = Map.get(q, :id) || Map.get(q, :ID),
          title = Context.quest_title(id),
          is_binary(title),
          title != "" do
        {id, String.downcase(String.trim(title)), String.trim(title)}
      end
    end)
  end

  defp quoted(nil, quest_id), do: "quest #{quest_id}"
  defp quoted(title, _quest_id), do: "'#{title}'"

  # -- the list a player picks from --------------------------------------------------------

  defp me(session) do
    position =
      case session[:entity] do
        %{position: {_, _, _} = p} -> p
        _ -> nil
      end

    %{world_id: session[:world_id], instance_id: session[:instance_id], position: position}
  end

  defp offer(session, kind, entries, opts),
    do:
      Map.put(session, @key, %{
        kind: kind,
        at: now(opts),
        entries: entries,
        command: opts[:command]
      })

  defp forget(session), do: Map.delete(session, @key)

  @doc "The session without the list a number picks from (a quest was chosen from it)."
  @spec clear_offer(map()) :: map()
  def clear_offer(session), do: forget(session)

  # `query` is the number of an entry of the list this connection was shown last, for this form, if it is
  # still fresh; otherwise it is searched for as typed.
  defp pick(query, kind, session, opts) do
    with %{kind: ^kind, at: at, entries: entries} = offered <- Map.get(session, @key),
         true <- Map.get(offered, :command) == opts[:command],
         true <- now(opts) - at <= @offer_ttl_ms,
         {n, ""} <- Integer.parse(query),
         true <- n >= 1 and n <= length(entries) do
      {:ok, Enum.at(entries, n - 1)}
    else
      _ -> :none
    end
  end

  defp now(opts), do: Keyword.get_lazy(opts, :now, fn -> System.monotonic_time(:millisecond) end)

  @doc """
  Build the `/c tp` lookup tables now, not in the first connection that asks for one. The spawn index
  reads every world's spawns.
  """
  @spec warm() :: :ok
  def warm do
    challenge_titles()
    creature_index()
    quest_titles()
    spawn_index()
    :ok
  end

  @doc """
  The term `build` makes, built once per node under `name` and read from `:persistent_term`. The first
  callers queue on a node-local lock and only the first builds; the build runs in a process of its own,
  so its garbage (the spawn index reads every world's spawns: 16.6 million words, past a connection's heap
  limit, #2490) never lands in the caller's heap. A build equal to `empty` (no data loaded) is returned
  and not kept. The term is never put again: see the module docs.
  """
  @spec built_once(atom(), term(), (-> term())) :: term()
  def built_once(name, empty, build) do
    key = {__MODULE__, name}

    case :persistent_term.get(key, nil) do
      nil ->
        :global.trans(
          {key, self()},
          fn ->
            case :persistent_term.get(key, nil) do
              nil ->
                kept? =
                  fn ->
                    term = build.()
                    if term != empty, do: :persistent_term.put(key, term)
                    term != empty
                  end
                  |> Task.async()
                  |> Task.await(:infinity)

                if kept?, do: :persistent_term.get(key), else: empty

              term ->
                term
            end
          end,
          [node()]
        )

      term ->
        term
    end
  end
end
