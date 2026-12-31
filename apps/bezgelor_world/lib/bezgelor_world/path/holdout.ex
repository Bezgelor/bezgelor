defmodule BezgelorWorld.Path.Holdout do
  @moduledoc """
  Holdouts, the rules (pure): the Soldier's (PathMission type 0) and the quest steps that are
  one (`BezgelorData.QuestHoldouts`). NexusForever has none; the run itself is the zone script
  `BezgelorWorld.Scripts.PathHoldout`.

  What comes from the client:

    * the event (PathSoldierEvent: type, maxTimeBetweenWaves, maxEventTime,
      initialSpawnTime) and its number of waves (PathSoldierEventWave rows);
    * the beacon that starts it (the Creature2 whose pathMissionIdSoldier is
      the mission, activated with spell 1817);
    * the level of its attackers and defend units: their own Creature2
      minLevel..maxLevel, never the beacon's;
    * the messages and their enums (PlayerPathSoldierEventMode: Inactive 0,
      Setup 1, InitialDelay 2, Active 3; PlayerPathSoldierResult: FailTimeOut 1,
      FailDefenceDeath 2, FailNoParticipants 4, FailLeaveArea 5, FailDeath 6,
      Success 9; PathSoldierEventType: Holdout 0, Defend 1, Timed 2,
      TimedDefend 3, TowerDefense 4, WhackAMole 5, WhackAMoleTimed 6,
      StopTheThieves 7, StopTheThievesTimed 8).

  Designed (docs/design/designed-values.md, "Paths"):

    * who attacks in each wave (`BezgelorData.Paths.holdout/1`: the creatures
      tagged with the mission in their designer description; 3 or 4 a wave,
      easy versions first and harder ones in the second half, the boss in the
      last wave; 1743 and 1572 have the waves of their recordings, and 1570 those of its twin);
    * how it is won: the timed kinds (Timed, TimedDefend, WhackAMoleTimed,
      StopTheThievesTimed) by lasting `maxEventTime`, with waves every
      `maxTimeBetweenWaves`; the others by killing every wave (the next wave
      comes `maxTimeBetweenWaves` after the last, or a pause after a wave is
      cleared (`clear_pause_ms/1`), whichever is sooner), failing when `maxEventTime` runs out. Defend kinds also fail
      when every defend unit died. TowerDefense is run as kill
      waves (its towers aren't built), and so are a WhackAMole kind whose burrows
      and a StopTheThieves kind whose items are not known (`thieves?/1`);
    * it fails when every participant died or left (#{80} units from the
      holdout's place).

  In a StopTheThieves kind (7, and 8 with a time) whose record has the `items`, its thieves do not fight while there is one for them: each runs to an
  item (`pick_item/3`), carries it off and is away with it at his exit; dead, he leaves it where he fell. The window
  counts what is not away. It is lost with the last item (`BezgelorWorld.Scripts.PathHoldout.Thieves`). The recording of
  "Supply Drop" (7443, event 388) shows the thieves, the carrying and the item where one fell, but no item lost. The
  recording of "Suspect Security Scheme" (1743) has two of three lost and is won with the last, so one who gets away counts as
  beaten. That the last item loses it is ours.

  In "Burrowed Menace" (1572, 1570; WhackAMole) the attackers come out of burrows, which can be killed before they open
  (`BezgelorWorld.Scripts.PathHoldout.Burrows`).

  A quest's timed holdout runs its waves as the kill kinds do, the next one `clear_pause_ms` after the last attacker
  dies (or `maxTimeBetweenWaves` after the last wave, whichever is sooner), and once the last has come runs them again
  from the first until its time is up (`repeats?/1`): the recording of "Striking Morale" (4805, event 107) shows six
  waves in its 90 s, the four rows of the event and then the first two again, each half a second to a few seconds
  after the last attacker of the one before died.

  A wave comes in close together, each from another side, as recorded: in "Conquer the Yeti" (156) three attackers
  appear side by side, and the next three somewhere else. A Soldier's comes at the client's point for it, where the
  data has one (in 1743 and 2079 one is drawn for each attacker, in 1570 and 1572 they come out of burrows), else at a side of
  the beacon (`entrance/5`); its pause is the measured one, where a recording shows it
  (`clear_pause_ms`). Under the players of "Terrible Tremors" (3177, 3224) the ground opens (`grounds`).

  A quest's holdout brings its own waves and pause (`clear_pause_ms`), read from recordings. Where a recording
  shows them running in from far off, its record has the points they come from (`attackers/2`), and a wave can
  come a while after it is announced (`wave_delay_ms/2`). Several attackers of a wave from one point stand side by side
  there, across their way (`abreast/2`). Its attackers can give up instead of dying (`yields` of the
  record); one that did counts as beaten at the end of its scene. Once the last wave has come and every attacker has
  given up, `maxEventTime` no longer ends the holdout as lost.
  """

  @leave_range 80.0
  @join_range 60.0
  @clear_pause_ms 3_000
  @default_initial_ms 10_000
  @default_between_ms 30_000
  @spawn_radius 20.0
  # Attackers with no point of their own come in as a group round one point, `entrance/5` ("Defend the Gate": out from
  # under the marker's icon on the recording's minimap; the Soldiers' "Conquer the Yeti": every wave together from one side).
  @group_radius 3.0
  # The sides a Soldier's wave without a point of the client's is tried on, and how far the ground of one it comes in at
  # may lie from the beacon's (m).
  @sides 8
  @level_ground 4.0
  # How far from the height it is given a unit is still put on the ground (`stand_on_ground/2` of `Zone.ScriptHooks`, m).
  @ground_snap 10.0

  @timed [2, 3, 6, 8]
  @defend [1, 3]
  @thieves [7, 8]

  # PlayerPathSoldierEventMode
  @doc false
  def mode(:inactive), do: 0
  def mode(:setup), do: 1
  def mode(:initial_delay), do: 2
  def mode(:active), do: 3

  # PlayerPathSoldierResult
  @doc false
  def result(:fail_timeout), do: 1
  def result(:fail_defence_death), do: 2
  def result(:fail_no_participants), do: 4
  def result(:fail_leave_area), do: 5
  def result(:fail_death), do: 6
  def result(:script_cancel), do: 8
  def result(:success), do: 9

  @doc "Is the event won by lasting its time (the timed kinds)?"
  def timed?(%{type: type}), do: type in @timed

  @doc "Does a timed holdout run its waves again once the last has come, the next one on a clear (a quest's)?"
  def repeats?(plan), do: quest?(plan) and timed?(plan)

  @doc "The wave row of the `n`-th wave released (from 0): a holdout that `repeats?/1` starts its rows again."
  def row(plan, n), do: if(repeats?(plan), do: rem(n, max(wave_count(plan), 1)), else: n)

  @doc "Does the event have units to defend?"
  def defend?(%{type: type, defend: defend}), do: type in @defend and defend != []

  @doc "Do its thieves carry items off (a StopTheThieves kind whose items are known)?"
  def thieves?(plan), do: Map.get(plan, :type) in @thieves and Map.get(plan, :items) != nil

  @doc """
  The item a thief at `from` goes for, of `items` (`%{guid, position, dropped?}`) without those in `taken` (another is
  after them), or nil. One that was dropped before the others, then the nearest: in the recording of "Supply Drop" the
  thieves of waves 2 and 3 each take the one the thief before them had dropped, the first takes the nearest.
  """
  @spec pick_item([map()], {number(), number(), number()}, [term()]) :: map() | nil
  def pick_item(items, {x, _, z}, taken) do
    items
    |> Enum.reject(&(&1.guid in taken))
    |> Enum.min_by(
      fn %{dropped?: dropped?, position: {ix, _, iz}} -> {not dropped?, (ix - x) ** 2 + (iz - z) ** 2} end,
      fn -> nil end
    )
  end

  @doc "How far a participant may go from the holdout before leaving it."
  def leave_range, do: @leave_range

  @doc "How near a Soldier must be to join when the holdout starts."
  def join_range, do: @join_range

  @doc "Pause after a wave is cleared before the next: the plan's own, else designed."
  def clear_pause_ms(%{clear_pause_ms: ms}) when is_integer(ms), do: scale(ms)
  def clear_pause_ms(_plan), do: scale(@clear_pause_ms)

  # Tests run holdouts faster (`config :bezgelor_world, :holdout_time_scale`).
  @doc false
  def scale(ms),
    do: max(round(ms * Application.get_env(:bezgelor_world, :holdout_time_scale, 1.0)), 1)

  @doc """
  Delay before the first wave: initialSpawnTime, else designed. A quest's holdout takes a 0 in the row as it is: the
  first wave of "Rowsdower at Stake" (event 316) comes a second or two after the post is used in its recording.
  """
  def initial_delay_ms(%{initial_spawn_time: ms}) when is_integer(ms) and ms > 0, do: scale(ms)
  def initial_delay_ms(%{initial_spawn_time: 0} = plan) when is_map_key(plan, :quest_id), do: scale(0)
  def initial_delay_ms(_), do: scale(@default_initial_ms)

  @doc "Time between waves (maxTimeBetweenWaves, else designed)."
  def between_waves_ms(%{max_time_between_waves: ms}) when is_integer(ms) and ms > 0,
    do: scale(ms)

  def between_waves_ms(_), do: scale(@default_between_ms)

  @doc "The event's time limit in ms (maxEventTime), or nil."
  def max_time_ms(%{max_event_time: ms}) when is_integer(ms) and ms > 0, do: scale(ms)
  def max_time_ms(_), do: nil

  @doc """
  Where wave `wave`'s `count` attackers appear: on a ring `radius` units
  (`spawn_radius/0`) around the point given, each wave turned a little so they
  don't stack.
  """
  @spec positions({number(), number(), number()}, non_neg_integer(), pos_integer(), number()) ::
          [{float(), float(), float()}]
  def positions({x, y, z}, wave, count, radius \\ @spawn_radius) do
    offset = wave * 0.7

    for i <- 0..(count - 1)//1 do
      angle = offset + 2 * :math.pi() * i / max(count, 1)
      {x + radius * :math.cos(angle), y / 1, z + radius * :math.sin(angle)}
    end
  end

  @doc "The creatures of a wave, one entry per creature to spawn."
  @spec wave_creatures(map(), non_neg_integer()) :: [non_neg_integer()]
  def wave_creatures(plan, wave_index) do
    case Enum.at(plan.waves, wave_index) do
      nil -> []
      %{spawns: spawns} -> for {creature, n} <- spawns, _ <- 1..n//1, do: creature
    end
  end

  @doc """
  The creatures of a wave, one `{creature, point}` per creature to spawn: the `{x, z}` or `{x, y, z}` a quest's record
  gives it, `{:any, points}` for one of several (`draw_points/1`), or nil for a place on the ring (`positions/4`).
  """
  @spec attackers(map(), non_neg_integer()) :: [
          {non_neg_integer(), BezgelorData.QuestHoldouts.point() | {:any, [BezgelorData.QuestHoldouts.point()]} | nil}
        ]
  def attackers(plan, wave_index) do
    from = Map.get(Enum.at(plan.waves, wave_index) || %{}, :from, [])
    for {creature, i} <- plan |> wave_creatures(wave_index) |> Enum.with_index(), do: {creature, Enum.at(from, i)}
  end

  @abreast_m 2.5
  # (a doorway is some 2.5 m wide)
  @doorway_m 1.0

  @doc """
  A wave's attackers with those from one point side by side there, #{@abreast_m} m apart, across their way to the
  holdout's place (the second argument): the canimid of "Hazard Pay" come as a pack. (Ours, as is the distance: at one
  point they would stand in each other.)
  """
  @spec abreast([{pos_integer(), tuple() | nil}], {number(), number(), number()}) :: [
          {pos_integer(), tuple() | nil}
        ]
  def abreast(attackers, {cx, _, cz}) do
    count = attackers |> Enum.map(&elem(&1, 1)) |> Enum.frequencies()

    {placed, _seen} =
      Enum.map_reduce(attackers, %{}, fn {creature, point}, seen ->
        nth = Map.get(seen, point, 0)
        side = (nth - (count[point] - 1) / 2) * @abreast_m

        {{creature, if(point && count[point] > 1, do: beside(point, side, cx, cz), else: point)},
         Map.put(seen, point, nth + 1)}
      end)

    placed
  end

  @doc """
  Where attacker number `i` of the `count` that come in together passes the doorway `door`: side by side, #{@doorway_m} m
  apart, across their way (from `at`).
  """
  @spec in_doorway({number(), number(), number()}, {number(), number(), number()}, non_neg_integer(), pos_integer()) ::
          {number(), number(), number()}
  def in_doorway({_, _, _} = door, {x, _, z}, i, count), do: beside(door, ((count - 1) / 2 - i) * @doorway_m, x, z)

  defp beside(point, side, cx, cz) do
    {x, z} = {elem(point, 0), elem(point, tuple_size(point) - 1)}
    way = max(:math.sqrt((cx - x) ** 2 + (cz - z) ** 2), 0.1)
    {x, z} = {x - (cz - z) / way * side, z + (cx - x) / way * side}
    if tuple_size(point) == 2, do: {x, z}, else: {x, elem(point, 1), z}
  end

  @doc """
  Where a wave's `count` attackers without a point of their own come in round (`positions/4`): one of the points its
  record names for the whole wave, drawn each time it is asked, else a quest's place, or a side of the Soldiers' beacon,
  #{20} m from it: the first of #{8}, tried from another one on for each wave, whose ground is about as high as the
  beacon's (`height` of `{x, z}`, nil where the map has no terrain) and which has ground for each of them, else the first
  that has ground for each of them, else the one tried first.
  """
  @spec entrance(
          map(),
          non_neg_integer(),
          {number(), number(), number()},
          non_neg_integer(),
          (number(), number() -> number() | nil)
        ) :: {number(), number(), number()}
  def entrance(plan, wave_index, place, count \\ 1, height \\ fn _x, _z -> nil end) do
    case Enum.at(plan.waves, wave_index) do
      %{one_of: [_ | _] = points} -> Enum.random(points)
      _ -> if quest?(plan), do: place, else: side(place, wave_index, count, height)
    end
  end

  # (the side tried first goes on by three eighths of a turn from wave to wave)
  defp side({_, y, _} = place, wave, count, height) do
    sides = positions(place, 0, @sides, @spawn_radius)
    own = rem(wave * 3, @sides)
    tried = Enum.drop(sides, own) ++ Enum.take(sides, own)

    within? = fn {x, _, z}, most ->
      ground = height.(x, z)
      ground == nil or abs(ground - y) <= most
    end

    # (an attacker is put on the ground only where that is near the beacon's height, `ground: true` of its spawn: the
    # ground under each one's own place counts, not under the middle of the side alone)
    stands? = fn side -> side |> positions(wave, max(count, 1), @group_radius) |> Enum.all?(&within?.(&1, @ground_snap)) end

    Enum.find(tried, &(within?.(&1, @level_ground) and stands?.(&1))) || Enum.find(tried, hd(tried), stands?)
  end

  @doc """
  A wave's attackers with a point drawn for each that can come from several: no two from the same one while there are
  enough of them.
  """
  def draw_points(attackers) do
    {drawn, _taken} =
      Enum.map_reduce(attackers, [], fn
        {creature, {:any, points}}, taken ->
          point = Enum.random(if points -- taken == [], do: points, else: points -- taken)
          {{creature, point}, [point | taken]}

        attacker, taken ->
          {attacker, taken}
      end)

    drawn
  end

  @doc "How long after the others of its wave each attacker comes (a quest's record), in the order of `attackers/2`."
  @spec late_ms(map(), non_neg_integer()) :: [non_neg_integer()]
  def late_ms(plan, wave_index) do
    late = Map.get(Enum.at(plan.waves, wave_index) || %{}, :late_ms, [])

    for {_creature, i} <- plan |> wave_creatures(wave_index) |> Enum.with_index() do
      case Enum.at(late, i, 0) do
        0 -> 0
        ms -> scale(ms)
      end
    end
  end

  @doc "How long after a wave is announced its attackers come (a quest's record), or 0; a late one comes `late_ms/2` after that."
  def wave_delay_ms(plan, wave_index) do
    case Enum.at(plan.waves, wave_index) do
      %{delay_ms: ms} when ms > 0 -> scale(ms)
      _ -> 0
    end
  end

  @doc """
  The client's number of the last wave released, `wave` of them in all: the `waveIndex` of its PathSoldierEventWave row.
  Most events number theirs 0, 1, 2 and on; 28 do not ("Gallow's Departed": 1, 2, 3, each three times over; the Soldier
  missions 1336, 1536, 1604 and 2279: from 1). The client's `GetWavesReleased` (WildStar64.exe 0x140616cf0) counts the
  different numbers up to the one it was sent, so the position in the list would leave that count behind. A holdout
  that runs its waves again (`repeats?/1`) sends its row's number again.
  """
  @spec wave_number(map(), non_neg_integer()) :: non_neg_integer()
  def wave_number(plan, wave) do
    index = row(plan, max(wave - 1, 0))
    plan.event |> BezgelorData.Paths.event_waves() |> Enum.map(& &1.waveIndex) |> Enum.dedup() |> Enum.at(index, index)
  end

  @doc "Is wave `wave_index` the boss wave?"
  def boss_wave?(plan, wave_index), do: match?(%{boss: true}, Enum.at(plan.waves, wave_index))

  @doc "The boss a quest's record names for wave `wave_index`, or nil."
  def boss_creature(plan, wave_index), do: Map.get(Enum.at(plan.waves, wave_index) || %{}, :boss_creature)

  @doc "The radius of the ring on which attackers without a point of their own appear round their entrance (`entrance/5`)."
  def spawn_radius, do: @group_radius

  @doc "How far from the beacon a Soldier's attackers come in at most: the farthest of the points read from the client (3224), and the group's ring."
  def spawn_range, do: 60.0 + @group_radius

  @doc "Is the plan a quest step's holdout (`BezgelorData.QuestHoldouts`), not a Soldier mission's?"
  def quest?(plan), do: is_map_key(plan, :quest_id)

  @doc "Number of waves."
  def wave_count(plan), do: length(plan.waves)
end
