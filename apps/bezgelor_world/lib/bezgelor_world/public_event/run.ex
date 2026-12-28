defmodule BezgelorWorld.PublicEvent.Run do
  @moduledoc """
  A public event that draws its run: the steps of its `sequence` are grouped into the stations a run
  picks among (`stations`), and each entry draws some of them, in a random order, before a fixed
  finale (`main_event`).

  The SuperMall in the Sky (world 3094, public event 679) is the event this is built for. Retail ran
  five different random mini-events, the mall's stations, and then its Main Event; the client tables
  give the sixteen steps the stations are made of but not which five a run played. The definition's
  `run` section says it (data, so later stations join by data alone):

      "run": {
        "draw": 5,
        "stations": [[[4609], [4485]], [[4567], [4566]], [[4574], [4476]], ...],
        "finished": [4609, 4567],
        "opening": [[4388]],
        "main_event": [[4578], [4577], [5060], [5061], [5062]],
        "main_event_objective": 4577,
        "main_event_data": "designed_live_event_stages.json",
        "redraw": true,
        "reward": {"currency": 9, "bronze": 10, "silver": 20, "gold": 30, "omnibits": {"bronze": 1, "silver": 1, "gold": 1}, "items": {"bronze": 85133, "silver": 85133, "gold": 85134}}
      }

  A station is a list of steps: a group of `sequence` steps that belongs together (the Deals step and
  its sub-step, the Doorbuster and the four presents). `stations` is the whole pool, every station
  the mall has a place for; `finished` names the ones a run may draw, each by its id (its first
  step, `station_id/2`). A station that is not on the list is never drawn, so it leaves no unit,
  prompt or objective in a run, and a run still completes and pays: a station joins the draw with
  one number added to `finished` once it is done. A run draws `draw` different finished stations
  (all of them when fewer are finished) with a generator started from its seed, so the same seed
  gives the same run (tests, a replay) and every finished station can come up. The `sequence` a
  drawn run plays is `opening`, then the steps of the stations in their drawn order (each step of a
  station a step of its own: the gather, then what it opens), then `main_event`. A drawn run's
  `run.stations` are the stations it drew (the whole pool is kept in `run.pool`), so the run counts
  what it plays.

  ## The pay

  The run pays once, when it is completed (the step `main_event_objective` succeeds), to each member of
  the event present at that moment: the pay of the run's medal (`run.reward`, read by `payout/2`): ColdCash
  by medal, one OmniBit, and a bag (gold the Winterfest Bonus Bag 85134, silver the Winterfest Promotional
  Pack 85133). The retail ColdCash amounts are gold 30 and silver 20, seen on the recorded scoreboards with
  their bags. Bronze pays 10 and the Promotional Pack (85133): the owner's decision, not retail (no recording
  shows a bronze run). The medal is the run's group medal points
  against the definition's thresholds, so nobody wins a quick station, leaves and starts over for it.
  `payout/2` reads the amount; someone who arrives for the Main Event is paid the same amount, and
  someone who is not in the event when it completes is paid nothing, and neither is anyone in a run
  that is lost or abandoned. A station's optional objectives pay nothing except through the medal
  points they score. The amounts go through the ordinary character-currency path, the player seeing the
  usual currency-gain feedback. The event's own end-of-event reward (its medal tier and the loot and
  achievements of it, `"medal": "points"` in the definition) is paid on top, as for any public event.
  """

  alias BezgelorData.LiveEventStages

  @random_key 0x5_7A_12
  # OmniBits are AccountCurrencyType 6.
  @omnibits_currency 6

  @type drawn :: %{
          seed: non_neg_integer(),
          stations: [[non_neg_integer()]],
          sequence: [[non_neg_integer()]]
        }

  # -- the draw ---------------------------------------------------------------------

  @doc """
  Draw a run of `definition`'s stations with seed `seed`: `%{seed, stations, sequence}`, where
  `stations` are the station groups drawn (each a list of steps), in the order the run plays them,
  and `sequence` is the sequence the event plays (opening, the stations, the Main Event).

  The drawn definition's `run.stations` are the drawn stations, so what the run counts and pays for
  is what it drew; the whole pool stays in `run.pool` (drawing it again draws from there).
  """
  @spec draw(map(), non_neg_integer()) :: drawn()
  def draw(definition, seed) when is_integer(seed) do
    run = Map.get(definition, :run) || %{}
    count = Map.get(run, :draw) || length(pool(definition)) || 0

    stations =
      definition
      |> pool()
      |> pick(count, seed)
      |> Enum.map(&steps/1)

    definition
    |> put_in([Access.key(:run, %{}), :pool], all_stations(definition))
    |> put_in([Access.key(:run, %{}), :stations], stations)
    |> Map.merge(%{
      seed: seed,
      stations: stations,
      sequence: opening(run) ++ Enum.flat_map(stations, & &1) ++ main_event(run)
    })
  end

  @doc """
  The steps a run can score points in, flattened to objective ids: its opening, the stations it drew
  that are finished (`run.finished`, so a station not on the list never counts, drawn or not), and its
  Main Event. The medal thresholds of a run are the share of the points of these steps and of the
  objectives that open beside them (`BezgelorWorld.PublicEvent.run_thresholds/1`). The definition's
  static `sequence` is not used: it is the undrawn list and has no finished station it leaves out.
  """
  @spec scoring_ids(map()) :: [non_neg_integer()]
  def scoring_ids(definition) do
    run = Map.get(definition, :run) || %{}
    finished = Map.get(run, :finished)

    stations = Map.get(run, :stations) || pool(definition)

    stations =
      case finished do
        nil -> stations
        list -> Enum.filter(stations, &(station_id(definition, &1) in list))
      end

    steps =
      (opening(run) ++ Enum.flat_map(stations, & &1) ++ main_event(run))
      |> List.flatten()

    alongside = Map.get(definition, :alongside, %{})
    offers = Map.get(definition, :offers, %{})

    beside = steps ++ Enum.flat_map(steps, &Map.get(alongside, &1, []))

    (beside ++ Enum.flat_map(beside, &Map.get(offers, &1, [])))
    |> Enum.uniq()
  end

  @doc """
  The station groups a run draws among: the finished ones (`run.finished`, each named by its id,
  `station_id/2`) of the whole pool of the definition's `run.stations` (`run.pool` once a run has
  been drawn from it), each a list of steps. A definition that names no `finished` draws among the
  whole pool.
  """
  @spec pool(map()) :: [[non_neg_integer()]]
  def pool(definition) do
    run = Map.get(definition, :run) || %{}

    all = all_stations(definition)

    case Map.get(run, :finished) do
      nil -> all
      finished -> Enum.filter(all, &(station_id(definition, &1) in finished))
    end
  end

  # The whole pool, finished or not, each station a list of its steps (a step a list of the
  # objectives it opens together: the AutoMania display count 4568 goes with the Chua display 5102).
  defp all_stations(definition) do
    run = Map.get(definition, :run) || %{}

    (Map.get(run, :pool) || Map.get(run, :stations) || [])
    |> Enum.map(&steps/1)
  end

  # A station's steps: a step named by one id becomes a one-id step, and a station already written
  # as a list of steps keeps them as they are (so drawing it again does not split a step).
  defp steps(group), do: Enum.map(List.wrap(group), &List.wrap/1)

  @doc """
  The Creature2 ids of the closed stations: every station the run does not finish is closed, whether
  it is one of `run.stations` or not. A closed station's creatures are the ids its objectives credit
  or cast at (with the objectives they open beside and succeed with), plus the units the definition
  ties to it in `run.units` (`station id => [Creature2 id]`: the units of a station that is not in the
  pool, such as Chain Store, or a unit the client names by its station). A creature an open station
  uses (credit, cast, or a unit tied to it) stays open, so no open station is left half-built. A
  closed station's creatures are not spawned (see `BezgelorWorld.Zone.InstanceHooks`), so nothing in
  its area can be used. A definition with no `run.finished` has no closed stations.
  """
  @spec closed_creatures(map()) :: [non_neg_integer()]
  def closed_creatures(definition) do
    run = Map.get(definition, :run) || %{}

    case Map.get(run, :finished) do
      nil ->
        []

      finished ->
        units = Map.get(run, :units) || %{}

        {open, closed} =
          Enum.split_with(all_stations(definition), &(station_id(definition, &1) in finished))

        tied = fn keep? ->
          for {station, ids} <- units, keep?.(station), id <- ids, do: id
        end

        closed_set =
          MapSet.new(creatures_of(definition, closed) ++ tied.(&(&1 not in finished)))

        open_set = MapSet.new(creatures_of(definition, open) ++ tied.(&(&1 in finished)))

        closed_set |> MapSet.difference(open_set) |> Enum.sort()
    end
  end

  defp creatures_of(definition, groups) do
    credit = Map.get(definition, :credit) || %{}
    abilities = Map.get(definition, :abilities) || %{}
    alongside = Map.get(definition, :alongside) || %{}
    succeed_with = Map.get(definition, :succeed_with) || %{}

    objectives =
      groups
      |> List.flatten()
      |> Enum.flat_map(&[&1 | Map.get(alongside, &1, []) ++ Map.get(succeed_with, &1, [])])

    for o <- Enum.uniq(objectives),
        c <- credited(credit, o) ++ Map.get(Map.get(abilities, o) || %{}, :creatures, []),
        uniq: true,
        do: c
  end

  defp credited(credit, o) do
    case Map.get(credit, o) do
      %{} = c -> Map.get(c, :activate, []) ++ Map.get(c, :kill, [])
      _ -> []
    end
  end

  @doc """
  Draw a run after another one has been played (`redraw`): the seed is worked forward from the seed
  of the run that ended and from how many runs came before it (`plays`), so the next entry plays a
  different set of stations rather than the same one again.
  """
  @spec draw_again(map(), drawn(), non_neg_integer()) :: drawn()
  def draw_again(definition, %{seed: seed}, plays \\ 1) do
    draw(definition, hash(seed, {plays, :next_run}))
  end

  # `count` different entries of `pool`, in a random order, from a generator started at `seed`.
  defp pick(pool, count, seed) do
    pool = Enum.uniq(pool)
    count = min(count, length(pool))
    {picked, _rest} = shuffled(pool, seed) |> Enum.split(count)
    picked
  end

  # A Fisher-Yates shuffle from a generator of the seed (`:rand.seed_s/2`): the same seed gives the
  # same order, and nothing else in the caller's process uses it.
  defp shuffled(list, seed) do
    state = :rand.seed_s(:exsss, {seed, @random_key, 0})

    {shuffled, _state} = shuffle(list, state, [])
    shuffled
  end

  defp shuffle([], state, acc), do: {acc, state}

  defp shuffle(list, state, acc) do
    {index, state} = :rand.uniform_s(:erlang.length(list), state)
    {item, rest} = List.pop_at(list, index - 1)
    shuffle(rest, state, [item | acc])
  end

  @doc "The steps a run's opening plays, as the definition gives them."
  @spec opening(map()) :: [[non_neg_integer()]]
  def opening(run), do: Enum.map(Map.get(run || %{}, :opening, []), &List.wrap/1)

  @doc """
  The objective whose success completes a run's Main Event and pays for it (`run.main_event_objective`),
  or nil when the run names none.
  """
  @spec main_objective(map() | nil) :: non_neg_integer() | nil
  def main_objective(run), do: Map.get(run || %{}, :main_event_objective)

  @doc """
  The steps a run's Main Event plays, each a list of objective ids (the definition's `run.main_event`,
  flattened step by step).
  """
  @spec main_steps(map() | nil) :: [[non_neg_integer()]]
  def main_steps(run) do
    run
    |> Map.get(:main_event, [])
    |> Enum.map(&List.flatten/1)
  end

  @doc "The steps a run's Main Event plays, as the definition gives them."
  @spec main_event(map()) :: [[non_neg_integer()]]
  def main_event(run), do: Enum.map(Map.get(run || %{}, :main_event, []), &List.wrap/1)

  @doc "The steps of every station in the definition's pool."
  @spec station_steps(map()) :: [non_neg_integer()]
  def station_steps(definition),
    do:
      definition
      |> stations()
      |> Enum.flat_map(&List.flatten/1)

  @doc """
  The station groups the definition plays, each a list of steps (a step a list of the objectives it
  opens together): `run.stations` is the whole pool, or the stations a drawn run picked.
  """
  @spec stations(map()) :: [[[non_neg_integer()]]]
  def stations(definition) do
    definition
    |> Map.get(:run)
    |> then(&Map.get(&1 || %{}, :stations, []))
    |> Enum.map(&steps/1)
  end

  @doc """
  The id a drawn station is known by: its first step (a station group's id in messages and tests).
  """
  @spec station_id(map(), [non_neg_integer()]) :: non_neg_integer() | nil
  def station_id(_definition, group), do: group |> List.flatten() |> List.first()

  @doc """
  The station group of the definition's pool that `step` belongs to, or nil. Its steps are in the
  order the run plays them, so the last of them is the step whose objectives complete the station.
  """
  @spec station_of(map(), non_neg_integer()) :: [[non_neg_integer()]] | nil
  def station_of(definition, step) do
    Enum.find(stations(definition), &(step in List.flatten(&1)))
  end

  @doc """
  Whether `step` completing is the completion of a station (it is one of a station's last step's
  objectives) or of the Main Event (it is `run.main_event_objective`): the steps the run's progress is counted at.
  A step in the middle of a station is not one, so a station of many steps pays once, when it is
  done.
  """
  @spec completes?(map(), non_neg_integer()) :: boolean()
  def completes?(definition, step) do
    case station_of(definition, step) do
      nil -> step == main_objective(Map.get(definition, :run))
      group -> step in List.last(group)
    end
  end

  @doc """
  Whether the station is done with these objective statuses (`%{objective id => status}`): every
  objective of its last step succeeded. A step may open more than one objective (the AutoMania
  display count 4568 and the Chua display 5102), and the station is won only once all of them are.
  """
  @spec station_done?(map(), non_neg_integer(), map()) :: boolean()
  def station_done?(definition, station, statuses) do
    case Enum.find(stations(definition), &(station_id(definition, &1) == station)) do
      nil -> false
      group -> Enum.all?(List.last(group), &(Map.get(statuses, &1) == :succeeded))
    end
  end

  @doc """
  The steps `run.main_event` names as its stages, read from the event's stage data
  (`main_event_data` in the 679 definition, `BezgelorData.LiveEventStages`).
  """
  @spec stages(map(), non_neg_integer()) :: [map()]
  def stages(definition, event_id) do
    case get_in(definition, [:run, :main_event_data]) do
      nil -> []
      _file -> LiveEventStages.stages(event_id)
    end
  end

  @doc """
  The line the announcer says as the Main Event stage counting `objective` opens (a LocalizedText
  id, `LiveEventStages.line/2`), or nil.
  """
  @spec stage_line(map(), non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def stage_line(definition, event_id, objective) do
    case get_in(definition, [:run, :main_event_data]) do
      nil -> nil
      _file -> LiveEventStages.line(event_id, objective)
    end
  end

  @doc """
  The line the announcer says as the run's showroom gather opens (a LocalizedText id,
  `LiveEventStages.gather_line/1`), or nil.
  """
  @spec gather_line(map(), non_neg_integer()) :: non_neg_integer() | nil
  def gather_line(definition, event_id) do
    case get_in(definition, [:run, :main_event_data]) do
      nil -> nil
      _file -> LiveEventStages.gather_line(event_id)
    end
  end

  @doc """
  The run's Main Event as `%{steps, gather, objective, stages}`: the sequence steps it plays, the
  showroom gather before it and its completing objective, and the stages (the stage data's, when the
  definition names a `main_event_data`).
  """
  @spec main_event_section(map(), non_neg_integer() | nil) :: map()
  def main_event_section(definition, event_id \\ nil) do
    steps = Map.get(definition, :run) |> main_event()
    stages = if event_id, do: stages(definition, event_id), else: []
    objectives = Enum.map(stages, & &1.objective)
    flat = List.flatten(steps)

    %{
      steps: steps,
      gather: List.first(flat),
      objective: main_objective(Map.get(definition, :run)),
      stages: stages,
      stage_objectives: objectives
    }
  end

  @doc """
  The station a step completes (`station_id/2`), or nil: the step is one of a station's last step's
  objectives. A step in the middle of a station, a station's optional objective and the Main Event's
  own step are none. `station_done?/3` says whether the whole last step is done.
  """
  @spec station_won(map(), non_neg_integer()) :: non_neg_integer() | nil
  def station_won(definition, step) do
    case station_of(definition, step) do
      nil -> nil
      group -> if step in List.last(group), do: station_id(definition, group), else: nil
    end
  end

  @doc """
  The objective a station is timed by (`run.time_goals`: station id => objective id), or nil. A
  station whose time goal failed (its minutes ran out and the run moved on without it) is not won.
  """
  @spec time_goal(map(), non_neg_integer()) :: non_neg_integer() | nil
  def time_goal(definition, station) do
    definition
    |> Map.get(:run, %{})
    |> Kernel.||(%{})
    |> Map.get(:time_goals, %{})
    |> Map.get(station)
  end

  @doc """
  The ColdCash a Signature account gets for a run's amount: a quarter more, rounded down (the recordings:
  20 gives 25, 30 gives 37). Applied by the zone (`{:run_currency, ...}`), not by `payout/2`.
  """
  @spec signature(non_neg_integer()) :: non_neg_integer()
  def signature(amount) when is_integer(amount) and amount >= 0,
    do: amount + div(amount * 25, 100)

  @doc """
  What a member of a completed run is paid, as reward actions (the `Rewards` forms: `{:currency, type,
  amount}`, `{:account_currency, id, amount, source}`, `{:item, item_id, count}`), or `[]` when the run's
  medal pays nothing or the definition has no run or reward. `medal_tier` is the run's medal (1 bronze,
  2 silver, 3 gold; 0 none). Every amount is data in `run.reward`, keyed by medal:

    * `bronze` / `silver` / `gold`: ColdCash (`currency`) by medal;
    * `omnibits`: OmniBits (account currency 6) by medal;
    * `items`: item ids by medal (the bags: `85134` gold; `85133` silver and bronze, the owner's decision for bronze).

  A medal with no entry in a map pays nothing of that kind.
  """
  @spec payout(map(), non_neg_integer()) :: [tuple()]
  def payout(definition, medal_tier) when medal_tier in 1..3 do
    reward = (Map.get(definition, :run) || %{})[:reward] || %{}
    medal = Enum.at(["bronze", "silver", "gold"], medal_tier - 1)
    # The OmniBits' source is this event, so the ledger names the public event that paid them.
    source = {:public_event, Map.get(definition, :id)}

    coin =
      if is_integer(reward[medal]),
        do: [{:run_currency, reward["currency"], reward[medal]}],
        else: []

    omnibits =
      for n when is_integer(n) and n > 0 <- [get_in(reward, ["omnibits", medal])],
          do: {:account_currency, @omnibits_currency, n, source}

    items =
      for id when is_integer(id) <- List.wrap(get_in(reward, ["items", medal])),
          do: {:item, id, 1}

    if is_integer(reward["currency"]), do: coin ++ omnibits ++ items, else: []
  end

  def payout(_definition, _medal_tier), do: []

  @doc false
  def hash(seed, key) when is_integer(seed), do: :erlang.phash2(key, 0x3FFF_FFFF) * 2 + seed
end
