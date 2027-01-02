defmodule BezgelorWorld.Quest.PrimalEnergyCoresTest do
  @moduledoc """
  "Jump through the primal energy core", the second step of six quests of Farside (world 1421): Geo-, Bio- and
  Hydro-Analysis (7918, 7920, 7921, Exile) and Terra-, Vita- and Aqua-Injection (7993, 7995, 7996, Dominion).

  Each step's marker reaches 10 m, and a recording of the live game has the player stand inside it for six seconds with the
  step not done (https://www.youtube.com/watch?v=swK4CKh8wYY&t=1080s, 18:00 to 18:06): it is done in the core alone
  (18:07). The places are in `designed_quest_areas.json`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{DesignedAreas, Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @world 1421
  @core_step 1

  # quest => {the step, its marker (WorldLocation2)}
  @cores %{
    7918 => {14_085, 30_515},
    7920 => {14_126, 30_516},
    7921 => {14_137, 31_123},
    7993 => {14_471, 32_050},
    7995 => {14_477, 32_051},
    7996 => {14_480, 32_052}
  }
  # The cores that stand free: their disc lies at the marker's height. An earth heap covers the disc of the other two
  # (7920, 7995), and the marker lies on its top.
  @flat [7918, 7921, 7993, 7996]
  @heaped [7920, 7995]

  # {metres from the marker, height over it}, from the client's own models: the floor of the room, the low wall round the
  # core, the dais inside it, the disc in the middle under the ball.
  @floor {9.5, -0.6}
  @outer_wall {11.2, 0.0}
  @dais {6.5, 0.0}
  @disc {2.0, 0.3}
  @highest_jump 6.0
  @directions for d <- 0..7, do: d * :math.pi() / 4

  defp marker(quest) do
    {_step, id} = @cores[quest]
    {:ok, l} = Store.get_world_location(id)
    {l.position0, l.position1, l.position2}
  end

  # The point `metres` from the marker of `quest` and `up` over it.
  defp at(quest, metres, up, angle \\ 0.0) do
    {x, y, z} = marker(quest)
    {x + metres * :math.cos(angle), y + up, z + metres * :math.sin(angle)}
  end

  # A player of `quest` whose data uplink stands, so the core is the step to do.
  defp player(quest) do
    log = QuestLog.new([%{id: quest, state: 1, flags: 0, objectives: [1, 0, 0], reset: nil}])
    %{character: %{id: nil, level: 30}, quests: log, guid: 1}
  end

  defp moved(info, position) do
    {info, _out} = PlayerQuests.moved(info, @world, position)
    info
  end

  defp done?(info, quest) do
    %{objectives: progress} = info.quests |> QuestLog.active() |> Enum.find(&(&1.id == quest))
    Enum.at(progress, @core_step) == 1
  end

  defp done_at?(quest, position), do: quest |> player() |> moved(position) |> done?(quest)

  test "the step is not done on the way to the core: on the floor, on the outer wall, on the dais" do
    for quest <- Map.keys(@cores),
        {where, {metres, up}} <- [floor: @floor, outer_wall: @outer_wall, dais: @dais],
        angle <- @directions do
      refute done_at?(quest, at(quest, metres, up, angle)),
             "#{quest}: done on the #{where}, #{metres} m from the marker"
    end
  end

  test "it is done by who stands on the disc of a free core, without a jump" do
    {metres, up} = @disc

    for quest <- @flat,
        angle <- @directions,
        do:
          assert(done_at?(quest, at(quest, metres, up, angle)), "#{quest}: not done on the disc")
  end

  test "it is done by who runs up the earth heap of a covered one" do
    # The reports of a client that ran up the heap of Vita-Injection: about 1.5 m apart.
    for quest <- @heaped do
      way = [{10.9, -3.7}, {9.2, -4.0}, {7.0, -2.9}, {5.4, -2.4}, {3.8, -1.9}, {2.4, -1.6}]

      {_info, done} =
        Enum.reduce(way, {player(quest), []}, fn {metres, up}, {info, done} ->
          info = moved(info, at(quest, metres, up))
          {info, done ++ [done?(info, quest)]}
        end)

      assert done == [false, false, false, false, true, true], "#{quest}: #{inspect(done)}"
    end
  end

  test "who flies through the core is not missed between two reports of the client" do
    # A client reports its place about every 135 ms, some 1.5 m apart at a run; here 3 m.
    for quest <- Map.keys(@cores),
        up <- [0.5, 3.0, @highest_jump - 0.2],
        first <- [0.0, 0.7, 1.5, 2.3],
        angle <- @directions do
      way = for n <- 0..8, do: at(quest, 12.0 - first - 3.0 * n, up, angle)
      info = Enum.reduce(way, player(quest), &moved(&2, &1))

      assert done?(info, quest),
             "#{quest}: flown through #{up} m over the marker, first report at #{12.0 - first} m"
    end
  end

  test "who passes high over the core has not done it" do
    for quest <- Map.keys(@cores), do: refute(done_at?(quest, at(quest, 0.0, 12.0)), "#{quest}")
  end

  test "a place of its own is taken as it is: the reach of a step that says 'through' is not added to it" do
    for {quest, {step, _marker}} <- @cores do
      {:ok, info} = Info.get(quest)
      objective = Enum.at(info.objectives, @core_step)
      assert objective.id == step
      assert ObjectiveRules.pass_through_text?(step)
      radius = DesignedAreas.get(step).radius

      assert ObjectiveRules.at_location?(objective, @world, at(quest, radius - 0.1, 0.3))
      refute ObjectiveRules.at_location?(objective, @world, at(quest, radius + 0.1, 0.3))
    end
  end

  # The other steps whose text says to go through something have a marker no larger than the thing, and keep it.
  test "no other step is changed" do
    through =
      for %{type: 22, id: id} <- Store.list(:quest_objectives),
          ObjectiveRules.pass_through_text?(id),
          do: id

    others = Enum.sort(through) -- Enum.map(Map.values(@cores), &elem(&1, 0))
    assert others == [6801, 6802, 6804, 8083, 9202, 9203, 9204, 15_200]
    for id <- others, do: assert(DesignedAreas.get(id) == nil)
  end
end
