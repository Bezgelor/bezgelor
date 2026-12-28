defmodule BezgelorWorld.Scripts.LoppGroomsmen do
  @moduledoc """
  "Where Have All the Groomsmen Gone?" (Quest2 5539, Whitevale, Softsnow Meadows; GitHub #2905 and #2564): the scenes
  retail's server script played, as a recording of the quest on the retail servers shows them (youtube mHBc_VcrU2Q,
  24:04 to 32:38).

  The objectives, by index: 0 "Find the wedding party caravan" (8204), 1 "Find the Lopp Groomsmen" (8307, count 4),
  2 to 5 the hidden, required talks to the groomsmen 24119-24122 (8239-8242). Steps 0 and 1 are this script's
  (`objectives:`), so no use, kill or walk does them by the general rules; the talks are the general rule's.

  The Creature2 rows of the five groomsmen and the Sickly Snoglug call them "Personal": each holder of the quest has
  their own (`only_for`), so one player's talk takes a groomsman from nobody else.

    * **The caravan**: a pumera (25637) keeps the groomsman 24218 on his rock. It runs off as the player comes near;
      closer still step 0 is done and he says his four lines. He is no groomsman to find: the step counts the four others.
    * **The snoglug** (25644) lies on the groomsman 24119. Inspecting it does not count: it dies, and he can be talked to.
    * **A talk** counts one; the groomsman gets up, looks at the player and says four lines, 6 s apart, and 6 s after
      the last runs off. 24120 is sick 1 s before each next line.
    * **The scenery** beside them (`designed_scenery.json`) is sent to a player whose quest has the caravan
      found and is not handed in (visibility prerequisite 8632, `BezgelorWorld.Zone.VisibilityGates`).

  Once the caravan is found, step 1 follows the talks: it is brought up to their number as the caravan is found, as a
  groomsman is talked to and as a holder of the quest comes into the world. Whether one of the four comes depends on his
  own talk, not on step 1, so a player whose count came from kills, before those stopped counting, still finishes.

  Timings are read at 1 to 3 frames a second. Designed (docs/design/designed-values.md, Quests): the two distances, the
  way and the speed of the runs, and the 3 s after which a runner is gone.
  """
  use BezgelorWorld.Script, map: 51, objectives: [8204, 8307]

  alias BezgelorWorld.Script.Context

  @quest 5539
  @accepted 1
  @achieved 2
  @caravan_step 8204
  @find_step 8307
  @count 4

  @lookout 24_218
  @pumera 25_637
  @snoglug 25_644
  @under_snoglug 24_119
  @sick 24_120
  @in_love 24_122

  # Creature2 => {its hidden talk's index, its place, yaw}: the 1 m marker of that talk (WorldLocation2 17756-17759).
  @groomsmen %{
    24_119 => {2, {3905.469, -955.865, -743.096}, 0.0},
    24_120 => {3, {3801.313, -925.805, -542.383}, 0.0},
    24_121 => {4, {3675.110, -921.702, -845.914}, -0.598},
    24_122 => {5, {3678.719, -936.227, -693.250}, 0.498}
  }
  # WorldLocation2 17755, the marker of step 0; 19131 and 19121, which no table names: 1 m from 24119 and beside the rock.
  @lookout_at {3793.674, -955.021, -719.848}
  @lookout_yaw 0.679
  @snoglug_at {3906.4, -956.1, -742.5}
  @snoglug_yaw 1.165
  @pumera_at {3799.8, -957.0, -715.1}
  @pumera_yaw 0.867

  @reeeow 263_107
  @lines %{
    24_218 => [217_901, 203_609, 203_610, 216_372],
    24_119 => [203_611, 216_391, 216_393, 216_394],
    24_120 => [203_613, 216_546, 216_547, 216_548],
    24_121 => [203_612, 216_428, 216_435, 216_439],
    24_122 => [203_614, 218_119, 218_118, 218_121]
  }
  @blaargg 219_208

  @talks 131
  @line_ms 6_000
  @sick_ms 5_000
  @first_line_ms 1_000
  @snoglug_dies_ms 500
  @gone_ms 3_000

  @run_speed 10.0
  @run_m 35.0
  # Best Man Seba 24116 in Wigwalli Village: "Lopp hop to village now".
  @village {3459.55, -941.711, -480.264}

  @class_names %{
    1 => "Warrior",
    2 => "Engineer",
    3 => "Esper",
    4 => "Medic",
    5 => "Stalker",
    7 => "Spellslinger"
  }

  @doc false
  def groomsmen, do: @groomsmen
  def lines, do: @lines
  def line_ms, do: @line_ms

  @impl true
  def on_load(_ctx), do: {[], %{}}

  # -- who has the scenes ---------------------------------------------------------------------------

  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx), do: set_up(ctx, player)
  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, @accepted, _old, ctx),
    do: set_up(ctx, player)

  # The last talk achieves the quest while its groomsman still speaks: his scene ends by itself.
  def on_quest_state_change(_player, @quest, @achieved, _old, _ctx), do: :ok
  def on_quest_state_change(%{guid: player}, @quest, _new, _old, ctx), do: take_away(ctx, player)
  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: take_away(ctx, player)

  # A private copy can leave at the end of its speech or when the player leaves mid-scene.
  def on_remove_from_map(%{type: :creature, creature_id: unit, guid: guid}, ctx)
      when is_map_key(@groomsmen, unit),
      do: {[], Map.delete(state(ctx), guid)}

  def on_remove_from_map(_entity, _ctx), do: :ok

  # The units of the open steps that do not stand yet, and step 1 brought up to the talks done.
  defp set_up(ctx, player) do
    case {Context.quest_state(ctx, player, @quest), Context.quest_objectives(ctx, player, @quest)} do
      {@accepted, [found | _] = progress} ->
        caravan = if found == 0, do: caravan(ctx, player), else: []

        groomsmen =
          for {unit, {index, at, yaw}} <- @groomsmen,
              Enum.at(progress, index) == 0,
              do: stand(ctx, player, unit, at, yaw)

        caravan ++ List.flatten(groomsmen) ++ caught_up(player, progress)

      _ ->
        :ok
    end
  end

  defp caravan(ctx, player) do
    spawn_once(ctx, player, @lookout, @lookout_at, @lookout_yaw) ++
      spawn_once(ctx, player, @pumera, @pumera_at, @pumera_yaw)
  end

  # The first groomsman comes with the snoglug's death.
  defp stand(ctx, player, @under_snoglug, _at, _yaw) do
    if Context.spawned(ctx, {@under_snoglug, player}) == [],
      do: spawn_once(ctx, player, @snoglug, @snoglug_at, @snoglug_yaw),
      else: []
  end

  defp stand(ctx, player, unit, at, yaw), do: spawn_once(ctx, player, unit, at, yaw)

  # (the level is given, Creature2's: without one the zone looks for it in every creature of the world)
  defp spawn_once(ctx, player, unit, at, yaw) do
    level = if unit == @snoglug, do: 1, else: 30

    if Context.spawned(ctx, {unit, player}) == [],
      do: [
        {:spawn, unit, at, only_for: player, tag: {unit, player}, yaw: yaw, level: level},
        {:set_flags, {:spawned, {unit, player}}, %{passive: true, invulnerable: true}}
      ],
      else: []
  end

  defp caught_up(player, [found, count | talks]) when found >= 1 do
    done = Enum.count(talks, &(&1 >= 1))

    if count < min(done, @count),
      do: [{:advance_objective, player, @find_step, min(done, @count) - count}],
      else: []
  end

  defp caught_up(_player, _progress), do: []

  defp take_away(ctx, player) do
    units = [@lookout, @pumera, @snoglug | Map.keys(@groomsmen)]

    # (a timer of a player's scene runs only while a unit of theirs stands: the last one, `:gone`, takes the unit away)
    case Enum.filter(units, &(Context.spawned(ctx, {&1, player}) != [])) do
      [] ->
        []

      standing ->
        timers =
          for(unit <- units, name <- [:gone, :run, :sick, :freed], do: {name, unit, player}) ++
            for(unit <- units, n <- 0..3, do: {:line, unit, player, n})

        for(name <- timers, do: {:cancel_timer, name}) ++
          for(unit <- standing, do: {:despawn, {:spawned, {unit, player}}})
    end
  end

  # -- the caravan ----------------------------------------------------------------------------------

  @impl true
  def on_signal(:near, %{player: player, unit: guid}, ctx) do
    quest = Context.quest_state(ctx, player, @quest)

    cond do
      # (whatever step 0 says: both borders can be crossed in one tick, and the caravan found first)
      Context.spawned(ctx, {@pumera, player}) == [guid] and quest in [@accepted, @achieved] ->
        scare(ctx, player, guid)

      Context.spawned(ctx, {@lookout, player}) == [guid] and quest == @accepted and
          match?([0 | _], Context.quest_objectives(ctx, player, @quest)) ->
        turn_to(ctx, guid, @lookout, player) ++ found(ctx, player)

      true ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # -- the scenes -----------------------------------------------------------------------------------

  @impl true
  def on_timer({:line, unit, player, n}, _data, ctx) do
    text = @lines |> Map.fetch!(unit) |> Enum.at(n)
    who = {:spawned, {unit, player}}

    # (`$(self.visual=131)` of the line: he talks with his hands.)
    [{:say, who, line(ctx, player, text)}, {:visual_effect, who, @talks}] ++
      if(unit == @in_love and n == 2, do: [{:creation_effects_end, who}], else: [])
  end

  # (`$(self.visual=13163,13161)` of the line: he is sick.)
  def on_timer({:sick, unit, player}, n, _ctx) do
    who = {:spawned, {unit, player}}

    [{:say, who, plain(@blaargg)}, {:visual_effect, who, 13_163}, {:visual_effect, who, 13_161}] ++
      if(n < 3, do: [{:timer, {:sick, unit, player}, @line_ms, n + 1}], else: [])
  end

  def on_timer({:run, unit, player}, _data, ctx) do
    case Context.spawned(ctx, {unit, player}) do
      [guid] -> run(ctx, guid, @village) ++ [{:timer, {:gone, unit, player}, @gone_ms}]
      _ -> :ok
    end
  end

  def on_timer({:gone, unit, player}, _data, _ctx), do: [{:despawn, {:spawned, {unit, player}}}]

  def on_timer({:freed, _unit, player}, _data, ctx) do
    {_index, at, yaw} = @groomsmen[@under_snoglug]
    [{:kill, {:spawned, {@snoglug, player}}} | spawn_once(ctx, player, @under_snoglug, at, yaw)]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @snoglug, guid: guid}, kind, ctx)
      when kind in [:activate, :plain] do
    if Context.spawned(ctx, {@snoglug, player}) == [guid],
      do: [
        {:set_flags, guid, %{invulnerable: false, no_loot: true, no_experience: true}},
        {:timer, {:freed, @snoglug, player}, @snoglug_dies_ms},
        {:timer, {:gone, @snoglug, player}, @snoglug_dies_ms + 4_500}
      ],
      else: :ok
  end

  def on_activate(%{guid: player}, %{creature_id: unit, guid: guid}, :interact, ctx)
      when is_map_key(@groomsmen, unit) do
    s = state(ctx)

    if Context.spawned(ctx, {unit, player}) == [guid] and s[guid] == nil do
      progress = Context.quest_objectives(ctx, player, @quest) || []
      # Keep the guard until the speaker leaves so a second talk cannot restart the scene.
      {turn_to(ctx, guid, unit, player) ++ speech(unit, player, 0) ++ caught_up(player, progress),
       Map.put(s, guid, true)}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # -- helpers --------------------------------------------------------------------------------------

  defp scare(ctx, player, guid) do
    [{:say, guid, plain(@reeeow)} | run(ctx, guid, away(@pumera_at, @lookout_at))] ++
      [{:timer, {:gone, @pumera, player}, @gone_ms}]
  end

  defp found(ctx, player) do
    [_ | rest] = Context.quest_objectives(ctx, player, @quest)

    [{:advance_objective, player, @caravan_step, 1}] ++
      caught_up(player, [1 | rest]) ++ speech(@lookout, player, @first_line_ms)
  end

  # As he starts to speak he looks at the player, and gets up (24119 lies, 24121 and 24218 cower: the effects they are
  # created with). The hearts over 24122 go on until his third line.
  defp turn_to(ctx, guid, unit, player) do
    up = if unit == @in_love, do: [], else: [{:creation_effects_end, guid}]

    # (the point at his own height: he turns and does not tilt)
    with %{position: {x, _, z}} <- Context.player(ctx, player),
         %{position: {_, y, _}} <- Context.creature(ctx, guid) do
      [{:face, guid, {x, y, z}} | up]
    else
      _ -> up
    end
  end

  # Four lines, then he runs off.
  defp speech(unit, player, delay) do
    lines = for n <- 0..3, do: {:timer, {:line, unit, player, n}, delay + n * @line_ms}
    sick = if unit == @sick, do: [{:timer, {:sick, unit, player}, @sick_ms, 0}], else: []
    lines ++ sick ++ [{:timer, {:run, unit, player}, delay + 4 * @line_ms}]
  end

  defp run(ctx, guid, toward) do
    from = Context.creature(ctx, guid).position
    [{:move_to, guid, toward(from, toward), @run_speed}]
  end

  defp toward({x, y, z} = from, {tx, _, tz} = to) do
    d = max(Context.distance(from, to), 0.001)
    {x + (tx - x) / d * @run_m, y, z + (tz - z) / d * @run_m}
  end

  defp away({x, y, z}, {fx, _, fz}), do: {x + (x - fx) * 10, y, z + (z - fz) * 10}

  # "Go away $(player.class)!"
  defp line(ctx, player, text) do
    name = with %{class: class} <- Context.player(ctx, player), do: @class_names[class]
    String.replace(plain(text), "$(player.class)", to_string(name || "you"))
  end

  # A line without the tag that names its speaker's gesture (`$(self.visual=131)`).
  defp plain(text_id) do
    case BezgelorData.get_text(text_id) do
      {:ok, text} -> text |> String.replace(~r/\$\(self\.visual=[\d,]+\)/, "") |> String.trim()
      _ -> ""
    end
  end

  defmodule Pumera do
    @moduledoc "The Frost-Striped Pumera by the rock (25637): who comes near scares it off (`BezgelorWorld.Scripts.LoppGroomsmen`)."
    use BezgelorWorld.Script, creature: 25_637, range: 15.0

    @impl true
    def on_enter_range(%{guid: player}, ctx),
      do: [{:signal, :map, :near, %{player: player, unit: Context.owner(ctx).guid}}]
  end

  defmodule GranokWoman do
    @moduledoc "A Granok woman passed out beside the groomsman 24121 (25632, `designed_scenery.json`): she lies as dead (Emotes 46, State_Dead)."
    use BezgelorWorld.Script, creature: 25_632

    @impl true
    def on_load(ctx), do: [{:stand_state, Context.owner(ctx).guid, 7, 46, :held}]
  end

  defmodule Lookout do
    @moduledoc "The groomsman on the rock (24218): who comes up to him has found the caravan (`BezgelorWorld.Scripts.LoppGroomsmen`)."
    use BezgelorWorld.Script, creature: 24_218, range: 7.0

    @impl true
    def on_enter_range(%{guid: player}, ctx),
      do: [{:signal, :map, :near, %{player: player, unit: Context.owner(ctx).guid}}]
  end
end
