defmodule BezgelorWorld.Scripts.HoverboardRace do
  @moduledoc """
  The three zTracks of The Hoverboard zPrix Invitational (LiveEvent 52): Celestial River Rush (10115, Celestion),
  Savannah Speedway (10116, Deradune) and Whitevale Wipeout (10117); GitHub #1641.

  "To complete the zTrack, go to the starting line on your hoverboard. When the race begins, ride through the four
  checkpoints in order until you reach the finish line" (the quests' "How does the zTrack work?"). The six steps of
  each quest are QuestObjective type 5 (Script): retail's server script did them. Each has a unit of its own, named
  for the quest and the step (Creature2 "HA15 - Q10116 - Checkpoint 1 - Deradune"), so the units are what does them.

    * `HoverboardRace.Start`: a rider with the quest who reaches the starting line sees the countdown (the client's
      StoryPanels 2508 to 2510, "3...", "2...", "1...", then "GO!") and the first step is done at GO, if the rider
      is still at the line. A rider who left starts the count again on coming back.
    * `HoverboardRace.Checkpoint`: the next step is done by riding through its ring, in order. A ring whose turn it
      is not does nothing. Two rings of a step (Deradune's second and fourth, a high and a low one) count alike.
      A player who stands in the ring and mounts there has it at the next look, as at the starting line.
    * `HoverboardRace.Finish`: the last step.
    * `HoverboardRace.Jump`: the jumps that carry a rider to a place (`Knock to Target`).

  There is no time limit and no best time: the client has neither for these quests. Without a hoverboard nothing
  counts, as every step says "on a hoverboard". The sizes of the rings, the second between two counts and the places
  of the Celestion and Whitevale units are ours (docs/design/designed-values.md, "The Hoverboard zPrix
  Invitational").
  """

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  # A quest's units and steps, in the order they are ridden (Quest2 objective0 to objective05), and the effect its
  # rider wears from the start to the finish ("zTrack Celestial River Rush Rider", "Given at Starting Line": a Fluff
  # row that lasts while step 1 is done, step 6 is not and the live event is on).
  @tracks [
    %{
      quest: 10_115,
      units: [71_711, 71_712, 71_713, 71_714, 71_715, 71_716],
      objectives: [19_335, 19_336, 19_337, 19_338, 19_340, 19_339],
      rider: 82_412
    },
    %{
      quest: 10_116,
      units: [71_866, 71_867, 71_868, 71_869, 71_870, 71_871],
      objectives: [19_370, 19_366, 19_367, 19_368, 19_369, 19_371],
      rider: 83_032
    },
    %{
      quest: 10_117,
      units: [71_848, 71_850, 71_851, 71_852, 71_853, 71_854],
      objectives: [19_359, 19_360, 19_361, 19_362, 19_363, 19_364],
      rider: 82_858
    }
  ]

  @accepted 1
  @panel_ms 1_000

  @doc "The Creature2 ids of the tracks' starting lines, checkpoints or finish lines."
  def units(:start), do: for(%{units: [start | _]} <- @tracks, do: start)

  def units(:checkpoint),
    do: for(%{units: units} <- @tracks, unit <- Enum.slice(units, 1..4), do: unit)

  def units(:finish), do: for(%{units: units} <- @tracks, do: List.last(units))

  @doc "The QuestObjective ids of the three quests."
  def objectives, do: Enum.flat_map(@tracks, & &1.objectives)

  @doc """
  The step the script's unit does for player `guid`, when it is that player's next one and they ride a hoverboard:
  `%{objective: id, rider: spell4_id}`, else nil.
  """
  def step(ctx, guid) do
    with %{creature_id: unit} <- Context.owner(ctx),
         %{} = track <- Enum.find(@tracks, &(unit in &1.units)),
         true <- Context.on_hoverboard?(ctx, guid),
         @accepted <- Context.quest_state(ctx, guid, track.quest),
         [_ | _] = progress <- Context.quest_objectives(ctx, guid, track.quest),
         index = Enum.find_index(track.units, &(&1 == unit)),
         ^index <- Enum.find_index(progress, &(&1 == 0)) do
      %{objective: Enum.at(track.objectives, index), rider: track.rider}
    else
      _ -> nil
    end
  end

  # The look round for a player in a ring who has not had its step yet: one who mounts there, or takes the quest.
  @look {:timer, :look, 1_000}

  @doc """
  Player `guid` is in the unit's ring: its step, done if it is their next one, with the effect `spell4_id` on them.
  Else the ring looks again (`look/4`) for as long as anybody is in it.
  """
  def pass(ctx, guid, spell4_id) do
    case step(ctx, guid) do
      nil -> [@look]
      step -> passed(guid, step, spell4_id)
    end
  end

  @doc "The look round of a ring, `range` m about the point `height` m above its unit."
  def look(ctx, range, height, spell4_id) do
    case Context.owner(ctx) do
      %{position: {x, y, z}} ->
        case Context.players_in_range(ctx, {x, y + height, z}, range) do
          [] ->
            :ok

          players ->
            done =
              for %{guid: guid} <- players, %{} = step <- [step(ctx, guid)] do
                passed(guid, step, spell4_id)
              end

            [@look | List.flatten(done)]
        end

      nil ->
        :ok
    end
  end

  defp passed(guid, step, spell4_id),
    do: [{:advance_objective, guid, step.objective, 1}, {:apply_aura, guid, spell4_id}]

  @doc "A line of the countdown in the middle of the player's screen."
  def panel(guid, text_id),
    do: {:packet, guid, ServerStoryPanelCustomShow.new(:urgent, text_id, duration_ms: @panel_ms)}
end

defmodule BezgelorWorld.Scripts.HoverboardRace.Start do
  @moduledoc "The starting lines of the zTracks (`BezgelorWorld.Scripts.HoverboardRace`): the countdown and the first step."

  # The radius of the starting line's marker (WorldLocation2 50703).
  @range 10.0

  use BezgelorWorld.Script,
    creature: BezgelorWorld.Scripts.HoverboardRace.units(:start),
    objectives: BezgelorWorld.Scripts.HoverboardRace.objectives(),
    range: @range,
    sweep: true,
    name: "HoverboardRaceStart"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.HoverboardRace, as: Race

  # StoryPanel 2508 to 2510, and "GO!".
  @count %{3 => 718_884, 2 => 718_885, 1 => 718_886}
  @go 705_365
  # "HA15 - Countdown Fluff", a Fluff row on the rider.
  @countdown 82_872
  @count_ms 1_000

  # The look round that catches a rider who mounts, or takes the quest, on the line.
  @look {:timer, :look, 1_000}

  # The state: the players being counted down.
  @impl true
  def on_load(_ctx), do: {[@look], MapSet.new()}

  @impl true
  def on_enter_range(player, ctx), do: count_down([player.guid], ctx)

  @impl true
  def on_timer(:look, _data, ctx) do
    {actions, counting} = count_down(near(ctx, @range), ctx)
    {[@look | actions], counting}
  end

  def on_timer({:count, guid}, count, ctx) do
    # (a rider may drift about the line during the count: twice its radius)
    ready = if guid in near(ctx, 2 * @range), do: Race.step(ctx, guid)

    case {ready, count} do
      {nil, _} ->
        {[], MapSet.delete(state(ctx), guid)}

      {step, 0} ->
        {[
           Race.panel(guid, @go),
           {:advance_objective, guid, step.objective, 1},
           {:apply_aura, guid, step.rider}
         ], MapSet.delete(state(ctx), guid)}

      _ ->
        [Race.panel(guid, @count[count]), {:timer, {:count, guid}, @count_ms, count - 1}]
    end
  end

  defp near(ctx, range) do
    case Context.owner(ctx) do
      %{position: at} -> for %{guid: guid} <- Context.players_in_range(ctx, at, range), do: guid
      nil -> []
    end
  end

  defp count_down(guids, ctx) do
    new = for guid <- guids, guid not in state(ctx), Race.step(ctx, guid) != nil, do: guid

    actions =
      for guid <- new,
          action <- [
            Race.panel(guid, @count[3]),
            {:apply_aura, guid, @countdown},
            {:timer, {:count, guid}, @count_ms, 2}
          ],
          do: action

    {actions, MapSet.union(state(ctx), MapSet.new(new))}
  end
end

defmodule BezgelorWorld.Scripts.HoverboardRace.Checkpoint do
  @moduledoc "The checkpoints of the zTracks (`BezgelorWorld.Scripts.HoverboardRace`)."

  # Chosen: the units hang 4 to 21 m over the ground, so the sphere is centred below them. A rider on the ground has
  # each of them within 13 m to the side (Deradune's first, the highest) or more.
  @range 20.0
  @height -6.0

  use BezgelorWorld.Script,
    creature: BezgelorWorld.Scripts.HoverboardRace.units(:checkpoint),
    range: @range,
    range_height: @height,
    sweep: true,
    name: "HoverboardRaceCheckpoint"

  alias BezgelorWorld.Scripts.HoverboardRace, as: Race

  # "HA15 - Hoverboard Race Objective Increment FX", a Fluff row on the rider.
  @passed 82_460

  @impl true
  def on_enter_range(player, ctx), do: Race.pass(ctx, player.guid, @passed)

  @impl true
  def on_timer(:look, _data, ctx), do: Race.look(ctx, @range, @height, @passed)
end

defmodule BezgelorWorld.Scripts.HoverboardRace.Finish do
  @moduledoc "The finish lines of the zTracks (`BezgelorWorld.Scripts.HoverboardRace`)."

  # The radius of the finish line's marker (WorldLocation2 50704).
  @range 21.0

  use BezgelorWorld.Script,
    creature: BezgelorWorld.Scripts.HoverboardRace.units(:finish),
    range: @range,
    sweep: true,
    name: "HoverboardRaceFinish"

  alias BezgelorWorld.Scripts.HoverboardRace, as: Race

  # "HA15 - Race Completion Fanfare".
  @finished 82_846

  @impl true
  def on_enter_range(player, ctx), do: Race.pass(ctx, player.guid, @finished)

  @impl true
  def on_timer(:look, _data, ctx), do: Race.look(ctx, @range, 0.0, @finished)
end

defmodule BezgelorWorld.Scripts.HoverboardRace.Jump do
  @moduledoc """
  The jumps of the zTracks that carry a rider to a place: Creature2 71910 "Hoverboard Jump (Triple) (Knock To) -
  Knock to Target", up Falkren Dam to its target 71911, and the two of Whitevale to 72057 and 72058.

  Each target has its jump spell ("Hoverboard Jump - Knock to Target - ..."), a ForcedMove of kind 9 (to a unit)
  with the flight's time and the height of its arc. Nothing in the client joins the pad to the spell but the names.
  The server flies the rider (`{:push, ..., flight: ...}`), as it does the Protogames Academy's launchers: the unit
  it takes along is the one the client steers, the hoverboard with its rider. A pad throws to the nearest target
  that is above it.
  """

  # The speed pads' trigger for the triple ramps (`speed_pads.json`).
  @range 4.0

  use BezgelorWorld.Script,
    creature: 71_910,
    range: @range,
    sweep: true,
    name: "HoverboardRaceJump"

  alias BezgelorWorld.Script.Context

  # Target => its spell, dataBits03 (ms) and dataBits06 (metres) of the spell's ForcedMove row.
  @targets %{
    71_911 => %{spell: 82_857, ms: 3_000, height: 10.0},
    72_057 => %{spell: 83_003, ms: 1_500, height: 15.0},
    72_058 => %{spell: 83_004, ms: 2_000, height: 20.0}
  }

  @doc "The jumps: target Creature2 id => `%{spell, ms, height}`."
  def targets, do: @targets

  @impl true
  def on_enter_range(player, ctx) do
    with true <- Context.on_hoverboard?(ctx, player.guid),
         {target, jump} <- target(ctx) do
      [
        {:visual, player.guid, jump.spell},
        {:push, player.guid, target, flight: %{ms: jump.ms, height: jump.height}}
      ]
    else
      _ -> :ok
    end
  end

  defp target(ctx) do
    %{position: {_, y, _} = from} = Context.owner(ctx)

    up =
      for {id, jump} <- @targets,
          %{position: {_, ty, _} = at} <- Context.creatures(ctx, id),
          ty > y,
          do: {Context.distance(from, at), at, jump}

    case Enum.sort(up) do
      [{_, at, jump} | _] -> {at, jump}
      [] -> nil
    end
  end
end
