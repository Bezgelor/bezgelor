defmodule Bezgelor.Runs.Story do
  @moduledoc """
  Turns a zone's notes into the events of the feed (version 1, docs/design/run-feed.md). No
  process, no database, no clock: notes, names and the time go in, events come out.

      story = Story.new(about)
      story = story |> Story.know(people) |> Story.tell(notes) |> Story.tick(now)
      {events, story} = Story.take(story)

  ## When a run starts

  At the first hit between a player and a creature. Whoever walks in and out again makes no run
  (`opened?/1`). Time 0 is that hit.

  ## Boss fights

  A fight starts when a boss and a standing player hit each other, and has every boss of the same
  encounter in it. It is

    * `won` when all of its bosses fell,
    * `wiped` when no player of the run stands any more,
    * `reset` when none of its bosses has been in combat for 3 seconds. A boss that is never in
      combat the usual way (a script's) is left alone for 30 seconds without a hit first.

  Several fights can go on at once.

  ## People

  A player's name, guild and lasting id come from `know/2`, by character. Without them a player is
  told of with class and level alone. A run holds 200 players
  (the protocol's limit); what others do in it is left out.
  """

  alias Bezgelor.Runs.Names

  # Designed (docs/design/designed-values.md, "The feed of runs").
  @quiet_ms 3_000
  @no_hit_ms 30_000
  @beat_ms 15_000
  @most_players 200
  @longest_ms 12 * 60 * 60 * 1_000
  # The protocol's limits, with some room.
  @most_units 9_000
  @most_fights 450

  @classes %{
    1 => "warrior",
    2 => "engineer",
    3 => "esper",
    4 => "medic",
    5 => "stalker",
    7 => "spellslinger"
  }
  @types %{1 => "physical", 2 => "tech", 3 => "magic"}
  @sends ~w(hit heal miss interrupt health loot)
  @most_drops 4_000
  @most_awards 8_000

  @typedoc "What the zone says about the run (`BezgelorWorld.Zone.RunHooks`), and what names it."
  @type about :: %{
          required(:world_id) => integer(),
          required(:kind) => :instance | :bosses,
          optional(:boss) => integer(),
          optional(:difficulty) => integer(),
          optional(:prime_level) => integer(),
          optional(:version) => String.t(),
          optional(:names) => module()
        }

  @typedoc "A player as the feed knows them. Without `:who` nothing else about them is sent."
  @type person :: %{
          optional(:who) => String.t(),
          optional(:name) => String.t(),
          optional(:guild) => %{id: integer(), who: String.t(), name: String.t()},
          optional(:leader) => boolean()
        }

  defstruct about: %{},
            names: Names,
            encounters: %{},
            # monotonic ms of time 0, or nil before the first hit
            start: nil,
            # the same moment as clients hear it
            started: nil,
            # the time of the last event sent, in the run's ms
            last: 0,
            out: [],
            # what is known of characters (`know/2`)
            people: %{},
            # guid => %{ref, character, class, level, in?, alive?, said}
            players: %{},
            # guid => %{ref, creature, boss?, fell?}
            units: %{},
            abilities: MapSet.new(),
            # guild id => {ref, who, name}, as it was said last
            guilds: %{},
            # encounter => %{n, units, left, fought?, quiet, hit, died?}
            fights: %{},
            fought: 0,
            # Pickup guid => run-local drop reference and count still to account for.
            pending: %{},
            drops: MapSet.new(),
            awards: 0,
            health: %{},
            # guid => {from, spell} of the last hit on a player
            struck: %{},
            won: MapSet.new(),
            boss_down: nil,
            boss_hit: nil,
            done?: false,
            over?: false

  @type t :: %__MODULE__{}

  @spec new(about()) :: t()
  def new(about) do
    names = Map.get(about, :names, Names)
    %__MODULE__{about: about, names: names, encounters: names.encounters(about)}
  end

  @doc "Has the run started?"
  @spec opened?(t()) :: boolean()
  def opened?(%{start: start}), do: start != nil

  @doc "Was there a boss fight in it?"
  @spec fought?(t()) :: boolean()
  def fought?(%{fought: n}), do: n > 0

  @doc "The characters in these notes that nothing is known of yet."
  @spec strangers(t(), [tuple()]) :: [integer()]
  def strangers(story, notes) do
    for(
      {:enter, _, _, character, _, _} <- notes,
      is_integer(character),
      not is_map_key(story.people, character),
      uniq: true,
      do: character
    )
  end

  @doc "What is known of characters: `%{character_id => person}`. For a player who is in the run already it is sent again."
  @spec know(t(), %{integer() => person()}) :: t()
  def know(story, people) do
    story = %{story | people: Map.merge(story.people, people)}

    if opened?(story) do
      story.players
      |> Enum.filter(fn {_, p} -> is_map_key(people, p.character) and p.in? end)
      |> Enum.sort_by(fn {_, p} -> p.n end)
      |> Enum.reduce(story, fn {guid, _}, s -> introduce_player(s, guid, last_moment(s)) end)
    else
      story
    end
  end

  @doc "The notes of a bundle, oldest first."
  @spec tell(t(), [tuple()]) :: t()
  def tell(%{over?: true} = story, _notes), do: story
  def tell(story, []), do: story

  # Only combine a full grant with its stack in the same zone tick. A later pickup
  # keeps its own time, even if we have not handed over the previous batch yet.
  def tell(story, [{:loot, t, boss, id, item, count}, {:award, _, id, player, count} | rest]) do
    story |> note({:loot, t, boss, id, item, count, player}) |> tell(rest)
  end

  def tell(story, [first | rest]), do: story |> note(first) |> tell(rest)

  @doc "Something is missing here: `lost` notes, or nil when nobody knows how many."
  @spec gap(t(), non_neg_integer() | nil) :: t()
  def gap(%{start: nil} = story, _lost), do: story

  def gap(story, lost),
    do:
      say(
        story,
        last_moment(story),
        "gap",
        if(is_integer(lost) and lost > 0, do: %{lost: lost}, else: %{})
      )

  @doc "Time has passed (`now`: monotonic ms): a boss that was left alone, and a sign of life."
  @spec tick(t(), integer()) :: t()
  def tick(%{start: nil} = story, _now), do: story
  def tick(%{over?: true} = story, _now), do: story

  def tick(story, now) do
    story =
      Enum.reduce(story.fights, story, fn {key, fight}, s ->
        if left_alone?(fight, now), do: over(s, key, now, "reset"), else: s
      end)

    if story.out == [] and time(story, now) - story.last >= @beat_ms,
      do: say(story, now, "beat", %{}),
      else: story
  end

  defp left_alone?(%{quiet: quiet}, now) when is_integer(quiet), do: now - quiet >= @quiet_ms
  defp left_alone?(%{fought?: false, hit: hit}, now), do: now - hit >= @no_hit_ms
  defp left_alone?(_fight, _now), do: false

  @doc """
  The run is over. It counts as finished when the instance was completed, or the world boss died.
  Nothing follows.
  """
  @spec finish(t(), integer()) :: t()
  def finish(%{start: nil} = story, _now), do: %{story | over?: true}
  def finish(%{over?: true} = story, _now), do: story

  def finish(story, now) do
    story = Enum.reduce(story.fights, story, fn {key, _}, s -> over(s, key, now, "reset") end)
    %{say(story, now, "end", %{finished: story.done?}) | over?: true}
  end

  @doc "Must it end now, whatever goes on? (The protocol has runs of at most 12 hours.)"
  @spec too_long?(t(), integer()) :: boolean()
  def too_long?(%{start: nil}, _now), do: false
  def too_long?(story, now), do: now - story.start >= @longest_ms - 60_000

  @doc "Is a player of the run in it right now?"
  @spec anybody?(t()) :: boolean()
  def anybody?(story), do: Enum.any?(story.players, fn {_, p} -> p.in? end)

  @doc "What the run is, for whoever writes it down: `%{world_id, place, difficulty, started_at}`."
  @spec facts(t()) :: map()
  def facts(story) do
    {:ok, at, _} = DateTime.from_iso8601(story.started)

    %{
      world_id: story.about.world_id,
      place: story.names.place(story.about),
      difficulty: difficulty(story.about),
      started_at: at
    }
  end

  @doc "The characters who are or were in it."
  @spec characters(t()) :: [integer()]
  def characters(story),
    do: for({_, p} <- story.players, p.character, uniq: true, do: p.character)

  @doc "The events since the last time, oldest first."
  @spec take(t()) :: {[map()], t()}
  def take(story), do: {Enum.reverse(story.out), %{story | out: []}}

  # -- notes -----------------------------------------------------------------------------

  defp note(story, {:enter, t, guid, character, class, level}) do
    before = Map.get(story.players, guid)
    n = (before && before.n) || map_size(story.players) + 1

    cond do
      not is_map_key(@classes, class) ->
        story

      n > @most_players ->
        story

      true ->
        alive? = Map.get(story.health, guid, 100) > 0

        player = %{
          n: n,
          ref: "p#{n}",
          character: character,
          class: class,
          level: level,
          in?: true,
          alive?: alive?,
          said: before && before.said
        }

        # (back after leaving: clients are told again)
        player = if before && not before.in?, do: %{player | said: nil}, else: player
        story = put_in(story.players[guid], player)
        if opened?(story), do: introduce_player(story, guid, t), else: story
    end
  end

  defp note(story, {:unit, _t, guid, creature, boss?}) do
    if is_map_key(story.units, guid) or map_size(story.units) >= @most_units,
      do: story,
      else:
        put_in(story.units[guid], %{
          ref: "u#{map_size(story.units) + 1}",
          creature: creature,
          boss?: boss?,
          fell?: false,
          loot_fight: nil,
          said?: false
        })
  end

  defp note(story, {:leave, t, guid}) do
    case story.players do
      %{^guid => %{in?: true} = player} ->
        story = put_in(story.players[guid], %{player | in?: false})
        story = if opened?(story), do: say(story, t, "leave", %{id: player.ref}), else: story
        anybody_standing(story, t)

      _ ->
        story
    end
  end

  # Who is there right now, from a zone some of whose notes were lost: nobody else is in it any more.
  defp note(story, {:here, t, guids}) do
    for({guid, %{in?: true}} <- story.players, guid not in guids, do: guid)
    |> Enum.sort()
    |> Enum.reduce(story, &note(&2, {:leave, t, &1}))
  end

  defp note(story, {:hit, t, from, to, lost, spell, detail}) do
    story = if fight?(story, from, to), do: open(story, t), else: story

    if opened?(story) do
      story = story |> engage(t, from, to) |> engage(t, to, from)

      story =
        if is_map_key(story.players, to), do: put_in(story.struck[to], {from, spell}), else: story

      {to, story} = ref(story, to, t)
      if to, do: say_hit(story, t, from, to, lost, spell, detail), else: story
    else
      story
    end
  end

  defp note(%{start: nil} = story, {:health, _t, health, _fighting}),
    do: %{story | health: Map.merge(story.health, Map.new(health))}

  defp note(story, {:health, t, health, fighting}) do
    story = %{story | health: Map.merge(story.health, Map.new(health))}
    story = Enum.reduce(health, story, &stands(&2, t, &1))
    story = say_health(story, t, health)
    fights(story, t, MapSet.new(fighting))
  end

  defp note(story, {:completed, _t}), do: %{story | done?: true}

  # Before the first hit nothing else counts.
  defp note(%{start: nil} = story, {:death, _t, guid, _by}), do: standing(story, guid, false)
  defp note(%{start: nil} = story, {:alive, _t, guid}), do: standing(story, guid, true)
  defp note(%{start: nil} = story, _note), do: story

  defp note(story, {:heal, t, from, to, health, shield, spell, detail}) do
    {to, story} = ref(story, to, t)
    {from, story} = ref(story, from, t)
    {spell, story} = ability(story, spell, t)
    {over, crit?, periodic?, multi?} = detail || {0, false, false, false}

    if to,
      do:
        say(
          story,
          t,
          "heal",
          slim(%{
            to: to,
            n: health,
            from: from,
            ability: spell,
            shield: shield,
            over: over,
            crit: crit?,
            periodic: periodic?,
            multi: multi?
          })
        ),
      else: story
  end

  defp note(story, {:miss, t, from, to, spell}) do
    {to, story} = ref(story, to, t)
    {from, story} = ref(story, from, t)
    {spell, story} = ability(story, spell, t)

    if to,
      do: say(story, t, "miss", slim(%{to: to, why: "deflect", from: from, ability: spell})),
      else: story
  end

  defp note(story, {:interrupt, t, by, to, spell}) do
    {to, story} = ref(story, to, t)
    {by, story} = ref(story, by, t)
    {spell, story} = ability(story, spell, t)

    if to && by,
      do: say(story, t, "interrupt", slim(%{from: by, to: to, ability: spell})),
      else: story
  end

  defp note(story, {:death, t, guid, by}) do
    case story.players do
      %{^guid => %{alive?: true} = player} ->
        {from, spell} = Map.get(story.struck, guid, {nil, nil})
        {spell, story} = if by == from, do: ability(story, spell, t), else: {nil, story}
        {by_ref, story} = ref(story, by, t)

        story
        |> say(
          t,
          "death",
          slim(%{
            id: player.ref,
            by: by_ref,
            ability: if(by_ref, do: spell),
            fall: by == :falling
          })
        )
        |> standing(guid, false)
        |> somebody_died()
        |> anybody_standing(t)

      _ ->
        story
    end
  end

  defp note(story, {:alive, t, guid}) do
    case story.players do
      %{^guid => %{alive?: false} = player} ->
        story |> say(t, "alive", %{id: player.ref}) |> standing(guid, true)

      _ ->
        story
    end
  end

  defp note(story, {:fell, t, guid, _how}) do
    case story.units do
      %{^guid => %{boss?: true} = unit} ->
        story = put_in(story.units[guid], %{unit | fell?: true, loot_fight: nil})
        story = %{story | boss_down: t, done?: story.done? or story.about.kind == :bosses}

        case Enum.find(story.fights, fn {_, fight} -> guid in fight.units end) do
          {key, fight} ->
            story = put_in(story.units[guid].loot_fight, fight.n)

            if Enum.all?(fight.units, &story.units[&1].fell?),
              do: over(story, key, t, "won"),
              else: story

          nil ->
            story
        end

      _ ->
        story
    end
  end

  defp note(story, {:loot, t, boss, id, item, count}),
    do: note(story, {:loot, t, boss, id, item, count, nil})

  defp note(story, {:loot, t, boss, id, item, count, recipient}) when item > 0 and count > 0 do
    case story.units[boss] do
      %{fell?: true, loot_fight: fight, ref: unit} when is_integer(fight) ->
        cond do
          MapSet.member?(story.drops, id) ->
            story

          MapSet.size(story.drops) >= @most_drops ->
            gap(story, 1)

          true ->
            drops = MapSet.put(story.drops, id)
            drop = "d#{MapSet.size(drops)}"

            pending =
              if recipient, do: story.pending, else: Map.put(story.pending, id, {drop, count})

            fields = %{
              fight: fight,
              boss: unit,
              drop: drop,
              item: item,
              count: count,
              name: story.names.item(item),
              to: recipient_ref(story, recipient)
            }

            say(%{story | pending: pending, drops: drops}, t, "loot", slim(fields))
        end

      _ ->
        story
    end
  end

  defp note(story, {:award, t, id, recipient, count}) when count > 0 do
    with {drop, left} when count <= left <- story.pending[id] do
      pending =
        if count == left,
          do: Map.delete(story.pending, id),
          else: Map.put(story.pending, id, {drop, left - count})

      story = %{story | pending: pending}

      case recipient_ref(story, recipient) do
        nil ->
          story

        _ when story.awards >= @most_awards ->
          gap(story, 1)

        to ->
          say(%{story | awards: story.awards + 1}, t, "award", %{drop: drop, to: to, count: count})
      end
    else
      _ -> story
    end
  end

  defp note(story, _unknown), do: story

  # Never introduce somebody just because they picked up an item.
  defp recipient_ref(story, guid) do
    case story.players[guid] do
      %{ref: ref, said: said} when not is_nil(said) -> ref
      _ -> nil
    end
  end

  # -- the start -------------------------------------------------------------------------

  # A player and a creature: only that starts a run. (A creature's own hit on another counts for nothing.)
  defp fight?(story, from, to) do
    (is_map_key(story.players, from) and is_map_key(story.units, to)) or
      (is_map_key(story.units, from) and is_map_key(story.players, to))
  end

  defp open(%{start: start} = story, _t) when start != nil, do: story

  defp open(story, t) do
    about = story.about
    started = about |> Map.get(:started, &now/0) |> started()

    story =
      say(%{story | start: t, started: started}, t, "run", %{
        place: %{world: about.world_id, name: story.names.place(about)},
        kind: if(about.kind == :bosses, do: "world_boss", else: "instance"),
        started: started,
        version: Map.get(about, :version, "unknown"),
        difficulty: difficulty(about),
        sends: @sends
      })

    here =
      story.players |> Enum.filter(fn {_, p} -> p.in? end) |> Enum.sort_by(fn {_, p} -> p.n end)

    story = Enum.reduce(here, story, fn {guid, _}, s -> introduce_player(s, guid, t) end)
    # (the zone says only what changes, so what it said before counts now)
    health = for {guid, _} <- here, percent = story.health[guid], do: {guid, percent}
    say_health(story, t, health)
  end

  defp now, do: DateTime.utc_now()

  defp started(%DateTime{} = at),
    do: at |> DateTime.truncate(:millisecond) |> DateTime.to_iso8601()

  defp started(fun) when is_function(fun, 0), do: started(fun.())

  defp difficulty(about) do
    name = if Map.get(about, :difficulty) == 1, do: "veteran", else: "normal"

    case Map.get(about, :prime_level) do
      n when is_integer(n) and n > 0 -> "prime #{n}"
      _ -> name
    end
  end

  # -- fights ----------------------------------------------------------------------------

  # `boss` and a standing `player` hit each other.
  defp engage(story, t, boss, player) do
    with %{^boss => %{boss?: true, fell?: false, creature: creature}} <- story.units,
         %{^player => %{alive?: true}} <- story.players do
      key = encounter(story, boss, creature)
      story = %{story | boss_hit: t}

      case story.fights do
        %{^key => fight} ->
          put_in(story.fights[key], %{fight | hit: t, units: Enum.uniq([boss | fight.units])})

        _ when story.fought >= @most_fights ->
          story

        _ ->
          pull(story, key, t, boss)
      end
    else
      _ -> story
    end
  end

  defp pull(story, key, t, boss) do
    units =
      for {guid, %{boss?: true, fell?: false, creature: creature}} <- story.units,
          encounter(story, guid, creature) == key,
          do: guid

    {refs, story} = Enum.map_reduce(units, story, &ref(&2, &1, t))
    n = story.fought + 1
    name = if length(units) > 1, do: story.encounters[story.units[boss].creature][:name]
    name = name || story.names.creature(story.units[boss].creature)

    fight = %{
      n: n,
      units: units,
      left: left(story, units) || 100,
      fought?: false,
      quiet: nil,
      hit: t,
      died?: false
    }

    say(%{story | fought: n, fights: Map.put(story.fights, key, fight)}, t, "pull", %{
      fight: n,
      name: name,
      units: refs
    })
  end

  # Bosses of one encounter fight together; a boss without one stands alone.
  defp encounter(story, guid, creature) do
    case story.encounters do
      %{^creature => %{id: id}} -> id
      _ -> guid
    end
  end

  defp left(story, units) do
    case for(guid <- units, percent = story.health[guid], do: percent) do
      [] -> nil
      percents -> Enum.max(percents)
    end
  end

  # Once a second: which bosses are in combat. The health of one that has just left it is no longer the fight's.
  defp fights(story, t, fighting) do
    fights =
      Map.new(story.fights, fn {key, fight} ->
        if Enum.any?(fight.units, &MapSet.member?(fighting, &1)),
          do:
            {key,
             %{fight | fought?: true, quiet: nil, left: left(story, fight.units) || fight.left}},
          else: {key, if(fight.fought?, do: %{fight | quiet: fight.quiet || t}, else: fight)}
      end)

    # (a boss that fights stands, whatever was noted before: the same unit came back)
    units =
      Enum.reduce(fighting, story.units, fn guid, units ->
        case units do
          %{^guid => %{fell?: true} = unit} -> Map.put(units, guid, %{unit | fell?: false})
          _ -> units
        end
      end)

    %{story | fights: fights, units: units}
  end

  defp over(story, key, t, result) do
    {fight, fights} = Map.pop!(story.fights, key)
    left = if result == "won", do: 0, else: fight.left
    story = %{story | fights: fights}
    story = if result == "won", do: %{story | won: MapSet.put(story.won, key)}, else: story
    say(story, t, "over", %{fight: fight.n, result: result, left: left})
  end

  defp somebody_died(story),
    do: %{
      story
      | fights: Map.new(story.fights, fn {key, fight} -> {key, %{fight | died?: true}} end)
    }

  # Nobody stands: every fight is lost. When they all left alive, it is only over.
  defp anybody_standing(story, t) do
    if Enum.any?(story.players, fn {_, p} -> p.in? and p.alive? end),
      do: story,
      else:
        Enum.reduce(story.fights, story, fn {key, fight}, s ->
          over(s, key, t, if(fight.died?, do: "wiped", else: "reset"))
        end)
  end

  defp standing(story, guid, alive?) do
    case story.players do
      %{^guid => player} -> put_in(story.players[guid], %{player | alive?: alive?})
      _ -> story
    end
  end

  # A death or a return that was lost on the way shows in the health.
  defp stands(story, t, {guid, percent}) do
    case story.players do
      %{^guid => %{alive?: true}} when percent == 0 -> note(story, {:death, t, guid, nil})
      %{^guid => %{alive?: false}} when percent > 0 -> note(story, {:alive, t, guid})
      _ -> story
    end
  end

  # -- who is who ------------------------------------------------------------------------

  defp introduce_player(story, guid, t) do
    player = story.players[guid]
    person = Map.get(story.people, player.character) || %{}
    person = if person[:who], do: person, else: Map.take(person, [:leader])
    {guild, story} = guild(story, person[:guild], t)

    event =
      slim(%{
        id: player.ref,
        class: @classes[player.class],
        level: if(is_integer(player.level) and player.level in 1..50, do: player.level),
        leader: person[:leader] == true,
        who: person[:who],
        name: person[:name],
        guild: guild
      })

    if player.said == event,
      do: story,
      else: put_in(say(story, t, "player", event).players[guid].said, event)
  end

  defp guild(story, nil, _t), do: {nil, story}

  defp guild(story, %{id: id, who: who, name: name}, t) do
    # (numbered as they come: the guild's own number is nobody's business outside)
    ref =
      case story.guilds do
        %{^id => {ref, _who, _name}} -> ref
        guilds -> "g#{map_size(guilds) + 1}"
      end

    if story.guilds[id] == {ref, who, name} do
      {ref, story}
    else
      story = put_in(story.guilds[id], {ref, who, name})
      {ref, say(story, t, "guild", %{id: ref, who: who, name: name})}
    end
  end

  # A unit's id for clients, which hear of the unit the first time it is used; nil for one they cannot hear of.
  defp ref(story, guid, t) do
    case story do
      %{players: %{^guid => %{said: said, ref: ref}}} when said != nil ->
        {ref, story}

      %{units: %{^guid => %{said?: true, ref: ref}}} ->
        {ref, story}

      %{units: %{^guid => unit}} ->
        event =
          slim(%{
            id: unit.ref,
            name: story.names.creature(unit.creature),
            creature: unit.creature,
            boss: unit.boss?
          })

        {unit.ref, put_in(say(story, t, "unit", event).units[guid].said?, true)}

      _ ->
        {nil, story}
    end
  end

  defp ability(story, id, t) when is_integer(id) and id > 0 do
    if MapSet.member?(story.abilities, id) do
      {id, story}
    else
      {id,
       say(%{story | abilities: MapSet.put(story.abilities, id)}, t, "ability", %{
         id: id,
         name: story.names.ability(id)
       })}
    end
  end

  defp ability(story, _id, _t), do: {nil, story}

  # -- events ----------------------------------------------------------------------------

  defp say_hit(story, t, from, to, lost, spell, detail) do
    fall? = from == :falling
    {from, story} = ref(story, from, t)
    {spell, story} = ability(story, spell, t)

    {shield, absorbed, over, type, crit?, periodic?, multi?} =
      detail || {0, 0, 0, nil, false, false, false}

    say(
      story,
      t,
      "hit",
      slim(%{
        to: to,
        n: lost,
        from: from,
        ability: spell,
        shield: shield,
        absorbed: absorbed,
        over: over,
        type: @types[type],
        crit: crit?,
        periodic: periodic?,
        multi: multi?,
        fall: fall?
      })
    )
  end

  defp say_health(story, t, health) do
    {of, story} =
      Enum.reduce(health, {%{}, story}, fn {guid, percent}, {of, story} ->
        case ref(story, guid, t) do
          {nil, story} -> {of, story}
          {ref, story} -> {Map.put(of, ref, percent), story}
        end
      end)

    if of == %{}, do: story, else: say(story, t, "health", %{of: of})
  end

  # What is nil, zero or false is left out, except the amount.
  defp slim(event),
    do: Map.reject(event, fn {key, value} -> key != :n and value in [nil, 0, false] end)

  # The run's clock never goes back: notes are in order, and what is noticed later is said now.
  defp say(story, t, kind, fields) do
    t = time(story, t)
    %{story | last: t, out: [Map.merge(fields, %{t: t, e: kind}) | story.out]}
  end

  # The last event's time as the notes count it.
  defp last_moment(story), do: story.start + story.last

  defp time(story, t) do
    t |> Kernel.-(story.start) |> max(story.last) |> min(@longest_ms)
  end
end
