defmodule BezgelorWorld.NextQuests do
  @moduledoc """
  `/c next`: where a player finds the next quests for their level (docs/design/player-commands.md).

  The answer has three parts: the finished quests to hand in, the quests open to the player in the region they
  are in, the nearest first, and the other regions that have quests for their level.

  A quest is suggested only when the server would give it to this player now: `QuestLog.accept/3` is asked, as
  if a giver stood in view. So the faction, race, class, level, earlier quests, alternatives, prerequisite,
  live event and the quests this server does not offer are the accept's own rules, and none is repeated here.
  Beyond that a suggestion needs a giver who stands in the open world and is not hostile to the player, and a
  quest level near the player's (`levels/1`). Nothing is changed by asking.

  The givers and their places are static, so they are collected once (`warm/0`).
  """

  alias BezgelorData.{Store, ZoneMap}
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.{Faction, PlayerCommands, TeleportShortcuts}
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Why

  require Logger

  # Designed (docs/design/designed-values.md, "Player commands for everyone").
  @below 4
  @above 2
  @near_shown 5
  @regions_shown 3
  @hand_ins_shown 5

  @achieved 2

  @compass ~w(north north-east east south-east south south-west west north-west)

  @type offer :: %{
          id: non_neg_integer(),
          title: String.t(),
          level: non_neg_integer(),
          repeats?: boolean(),
          giver: String.t(),
          world_id: non_neg_integer(),
          region: String.t(),
          position: {float(), float(), float()},
          distance: float() | nil,
          direction: String.t() | nil
        }

  @doc "Run `/c next <text>`: the lines to show. `opts` (tests): `:snapshot` replaces the zone call."
  @spec run(String.t(), map(), keyword()) :: [String.t()]
  def run(text, session, opts \\ []) do
    if String.downcase(String.trim(text)) in ["help", "?"] do
      help()
    else
      case Keyword.get_lazy(opts, :snapshot, fn -> PlayerCommands.snapshot(session) end) do
        {:ok, snap} ->
          found = suggest(snap)

          Logger.info(
            "[Next] character #{session[:character_id]} asked: #{length(found.near)} near, " <>
              "#{length(found.regions)} other regions"
          )

          lines(found)

        {:error, _} ->
          ["You can only use /c next in the world."]
      end
    end
  end

  @doc "The lines of `/c next help`."
  @spec help() :: [String.t()]
  def help do
    [
      "/c next shows where to find quests for your level: what you can hand in, the nearest quests open to you, and other regions that have some.",
      "For a quest you already have, type /c why quest."
    ]
  end

  @doc "The quest levels suggested to a player of `level`."
  @spec levels(pos_integer()) :: Range.t()
  def levels(level), do: (level - @below)..(level + @above)//1

  @doc """
  What `/c next` has to say to the player of a zone snapshot (`BezgelorWorld.Zone.CommandHooks.snapshot/3`):
  `hand_in` (`{title, receivers}`, no receivers for a quest handed in on the communicator), `in_progress` (how
  many quests), `full?` (the log takes no more), `here` (the region's name), `near` (every open quest of this
  region, those that can be done once first, then the nearest) and `regions` (the others, the one with the most
  quests first).
  """
  @spec suggest(map()) :: map()
  def suggest(snap) do
    active = QuestLog.active(snap.log)
    full? = QuestLog.counted_active(snap.log) >= QuestLog.max_active()
    here = region(snap.world_id, snap.zone_id, snap.position)
    offers = if full?, do: [], else: offers(snap)

    {near, away} =
      Enum.split_with(offers, &(&1.world_id == snap.world_id and &1.region == here))

    %{
      level: level(snap),
      hand_in: hand_ins(active, snap),
      in_progress: Enum.count(active, &(&1.state != @achieved)),
      full?: full?,
      here: here,
      near: Enum.sort_by(near, &{&1.repeats?, &1.distance || 0.0, &1.id}),
      regions: regions(away, level(snap))
    }
  end

  @doc "The words for `suggest/1`."
  @spec lines(map()) :: [String.t()]
  def lines(found) do
    hand_in_lines(found.hand_in) ++
      progress_lines(found.in_progress) ++
      cond do
        found.full? ->
          ["Your quest log is full. Hand in or abandon a quest to take another."]

        found.near == [] and found.regions == [] ->
          [
            "No other quest for level #{found.level} is open to you now. A new level or a finished quest may open more."
          ]

        true ->
          near_lines(found) ++ region_lines(found.regions)
      end
  end

  @doc "The compass direction from one position to another (north is -z, east is +x)."
  @spec direction({number(), number(), number()}, {number(), number(), number()}) :: String.t()
  def direction({ax, _ay, az}, {bx, _by, bz}) do
    sector = round(:math.atan2(bx - ax, az - bz) / (:math.pi() / 4))
    Enum.at(@compass, Integer.mod(sector, 8))
  end

  @doc "Collect the quest givers and their places now, not in the first connection that asks."
  @spec warm() :: :ok
  def warm do
    index()
    :ok
  end

  # -- the quests open to the player -------------------------------------------------------------

  defp offers(snap) do
    wanted = levels(level(snap))
    ctx = accept_context(snap)
    faction = Map.get(snap.character, :faction_id)
    reputation = Map.get(snap.unit, :reputation) || %{}

    for quest <- index(),
        quest.level in wanted,
        open?(quest, snap.log, ctx),
        giver = nearest_giver(quest.givers, snap, faction, reputation),
        giver != nil do
      here? = giver.world_id == snap.world_id

      %{
        id: quest.id,
        title: quest.title,
        level: quest.level,
        repeats?: quest.repeats?,
        giver: giver.name,
        world_id: giver.world_id,
        region: giver.region,
        position: giver.position,
        distance: if(here?, do: distance(snap.position, giver.position)),
        direction: if(here?, do: direction(snap.position, giver.position))
      }
    end
  end

  defp accept_context(snap) do
    character = snap.character

    %{
      level: level(snap),
      faction: Map.get(character, :faction_id),
      race: Map.get(character, :race),
      class: Map.get(character, :class),
      meets_prerequisite: &Prerequisite.met?(&1, snap.unit)
    }
  end

  defp open?(quest, log, ctx) do
    visible = MapSet.new(quest.givers, & &1.creature_id)

    match?(
      {:ok, _log, _events},
      QuestLog.accept(log, quest.id, Map.put(ctx, :visible_creatures, visible))
    )
  end

  # The nearest in the player's world, else the first of another one.
  defp nearest_giver(givers, snap, faction, reputation) do
    givers
    |> Enum.reject(&hostile?(&1, faction, reputation))
    |> Enum.min_by(
      &if(&1.world_id == snap.world_id,
        do: {0, distance(snap.position, &1.position)},
        else: {1, &1.world_id}
      ),
      fn -> nil end
    )
  end

  defp hostile?(%{faction: theirs}, ours, reputation)
       when is_integer(theirs) and is_integer(ours),
       do: Faction.client_disposition(ours, theirs, reputation) == :hostile

  defp hostile?(_giver, _ours, _reputation), do: false

  defp regions(offers, level) do
    offers
    |> Enum.group_by(& &1.region)
    |> Enum.map(fn {region, quests} ->
      {low, high} = quests |> Enum.map(& &1.level) |> Enum.min_max()

      first =
        Enum.min_by(quests, &{&1.repeats?, abs(&1.level - level), &1.distance || 0.0, &1.id})

      %{region: region, count: length(quests), levels: {low, high}, first: first}
    end)
    |> Enum.sort_by(&{-&1.count, &1.region})
  end

  # -- the quests the player has -----------------------------------------------------------------

  defp hand_ins(active, snap) do
    for %{state: @achieved, id: id} <- Enum.sort_by(active, & &1.id),
        title = Context.quest_title(id),
        {:ok, result} <- [Why.Quest.hand_in(id, snap)],
        receivers = receivers(result),
        receivers != nil,
        do: {title, receivers}
  end

  defp receivers({where, names}) when where in [:ready, :far], do: names
  defp receivers(:communicator), do: []
  defp receivers(_), do: nil

  # -- the givers --------------------------------------------------------------------------------

  # [%{id, title, level, repeats?, givers: [%{creature_id, name, faction, world_id, region, position}]}]: every
  # quest with a giver in the open world.
  defp index, do: TeleportShortcuts.built_once(:next_quests, [], &build/0)

  defp build do
    quests =
      for row <- Store.list(:quests),
          id = Map.get(row, :id) || Map.get(row, :ID),
          givers = Relations.givers(id),
          givers != [],
          {:ok, info} <- [Info.get(id)],
          title = Context.quest_title(id),
          do: {info, String.trim(title), givers}

    places = givers_places(Enum.flat_map(quests, &elem(&1, 2)))

    for {info, title, givers} <- quests,
        givers = Enum.flat_map(givers, &Map.get(places, &1, [])),
        givers != [] do
      %{
        id: info.id,
        title: title,
        level: Info.field(info, :conLevel),
        repeats?: Info.take_again?(info),
        givers: givers
      }
    end
  end

  defp givers_places(ids) do
    ids = Enum.uniq(ids)
    named = Map.new(ids, &{&1, {name(&1), faction(&1)}})

    ids
    |> TeleportShortcuts.places()
    |> Enum.reject(&(BezgelorData.Instances.for_world(&1.world_id) != nil))
    |> Enum.map(fn place ->
      {name, faction} = Map.fetch!(named, place.creature_id)

      %{
        creature_id: place.creature_id,
        name: name,
        faction: faction,
        world_id: place.world_id,
        region: region(place.world_id, place.area_id, place.position),
        position: place.position
      }
    end)
    |> Enum.group_by(& &1.creature_id)
  end

  defp name(creature_id) do
    case BezgelorData.get_creature_with_name(creature_id) do
      {:ok, %{name: name}} when is_binary(name) and name != "" -> String.trim(name)
      _ -> nil
    end
  end

  defp faction(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{factionId: faction}} when is_integer(faction) and faction > 0 -> faction
      _ -> nil
    end
  end

  # The name on the client's map. A unit placed with no zone takes the one its position lies in.
  defp region(world_id, zone_id, position) do
    zone_id =
      if is_integer(zone_id) and zone_id > 0 do
        zone_id
      else
        case ZoneMap.zone_at(world_id, position) do
          {:ok, id} -> id
          _ -> nil
        end
      end

    Context.world_name(world_id, zone_id) || TeleportShortcuts.world_name(world_id)
  end

  # -- words -------------------------------------------------------------------------------------

  defp hand_in_lines([]), do: []

  defp hand_in_lines(quests) do
    {shown, rest} = Enum.split(quests, @hand_ins_shown)
    more = if rest == [], do: "", else: ", and #{length(rest)} more"

    ["Ready to hand in: " <> Enum.map_join(shown, ", ", &hand_in_text/1) <> more <> "."]
  end

  defp hand_in_text({title, []}), do: "'#{title}'"
  defp hand_in_text({title, [name | _]}), do: "'#{title}' (#{name})"

  defp progress_lines(0), do: []
  defp progress_lines(1), do: ["You have 1 quest in progress. /c why quest explains it."]

  defp progress_lines(n),
    do: ["You have #{n} quests in progress. /c why quest explains the tracked one."]

  defp near_lines(%{near: [], here: here, level: level}),
    do: ["No other quest for level #{level} is open to you in #{here}."]

  defp near_lines(%{near: near, here: here, level: level}) do
    {shown, rest} = Enum.split(near, @near_shown)
    more = if rest == [], do: [], else: ["And #{length(rest)} more in #{here}."]

    rows =
      for {quest, n} <- Enum.with_index(shown, 1),
          do: "#{n}. #{quest_text(quest)}, #{round(quest.distance)} m #{quest.direction}"

    ["Quests for level #{level} in #{here}:" | rows] ++ more
  end

  defp region_lines([]), do: []

  defp region_lines(regions) do
    ["Elsewhere:"] ++
      for %{region: region, count: count, levels: levels, first: first} <-
            Enum.take(regions, @regions_shown) do
        quests = if count == 1, do: "1 quest", else: "#{count} quests"
        "#{region}: #{quests}, #{levels_text(levels)}. For example #{quest_text(first)}."
      end
  end

  defp quest_text(quest) do
    daily = if quest.repeats?, do: ", repeatable", else: ""
    from = if quest.giver, do: " from #{quest.giver}", else: ""
    "'#{quest.title}' (level #{quest.level}#{daily})#{from}"
  end

  defp levels_text({level, level}), do: "level #{level}"
  defp levels_text({low, high}), do: "levels #{low} to #{high}"

  defp level(snap), do: snap.level || Map.get(snap.character, :level) || 1

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
