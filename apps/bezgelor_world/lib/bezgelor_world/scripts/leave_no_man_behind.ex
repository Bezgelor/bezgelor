defmodule BezgelorWorld.Scripts.LeaveNoManBehind do
  @moduledoc """
  "Leave No Man Behind" (Quest2 4799, Exile, Noxbane Prison Camp in Galeras; GitHub #3035): what hacking a Fence Control
  Panel and opening Kendra's cage do, as a recording of the retail quest shows it ([Ghost Ravenstorm, captured 2016 to
  2018](https://www.youtube.com/watch?v=YF28O2IInvY&t=6459), 107:39 to 109:17; docs/design/designed-values.md, Quests).
  The credit of a use is the general rules' (a panel frees the four captives of its pen and counts four,
  `Quest.ObjectiveRules.pieces/1`).

    * **The pen** has a panel (22429), a gate (17803) and four Captive Exiles (17767 to 17770). The gate swings open as
      the panel is hacked. A second later the captives start to run, one after the other, out through the gate and away.
      The pen stays open and empty, and its panel stays in its place, no longer offered.
    * **Kendra Fellrock** (17799) goes from the player's view as the step is done: her Creature2 visibility prerequisite
      5370 is that step. The quest's copy of her (17802, "Quest Giver - Vignette") stands in the open cage in her place,
      thanks the player, and runs off 3.7 s later. Warden Ranix's call comes at once. The cage (17917) opens in the
      client by itself (its animation priorities read the step).
    * **A failed hack** (the panel's window: two presses at 1 s and 2 s) sets off an alarm. No recording shows one; the
      client's tables have the two units it brings: 23352 "Q4799 - Alarm Light - ... - CSI Fail" and 23357 "ICI Sentry -
      CSI Fail Spawn, cleans up on timer". The light stands at the panel, the sentry comes at the player from the gate.
      Places and times are designed.

  The gate, the captives' run and Kendra's scene are the player's alone: for everybody else the pens are shut and the
  captives in them. A pen shuts again after
  its panel's respawn time (300 s), when a hack of it counts again; dropping the quest shuts them at once. Once the quest
  is achieved the client data hides every captive from the player (Creature2 visibility prerequisite 12922).

  Where the runners go once out of the recording's picture is designed: along the camp's patrol ways (Spline2 10525,
  10526 and 10529) towards its edge, where they vanish.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorProtocol.Packets.World.{ServerEntityStandState, ServerUnitInUse}
  alias BezgelorWorld.Script.Context

  @quest 4799
  # QuestState: accepted, and achieved (the last use is counted before this hears of it).
  @on_quest [1, 2]
  @completed 3
  @panel 22_429
  @gate 17_803
  @gate_display 23_431
  @captives [17_767, 17_768, 17_769, 17_770]
  @captive_outfit 8_980
  @cage 17_917
  @caged 17_799
  @kendra 17_802
  @kendra_outfit 9_170
  @thanks 307_178
  @ranix 17_921
  @ranix_call 169_156

  # The panels' respawn time in the capture.
  @open_ms 300_000
  # Read from the recording: the first captive starts 1.0 to 1.3 s after the hack, the others within the next second.
  @first_ms 1_000
  @next_ms 300
  @swap_ms 400
  @kendra_ms 3_700
  # They cross the 5 to 10 m to the player in about a second.
  @run_speed 8.0

  # The ways out: the nodes of the camp's own patrol splines.
  @west_way [{4669.3, -881.7, -3069.1}, {4664.3, -881.4, -3064.0}, {4651.5, -879.9, -3058.3}]
  @east_way [
    {4701.2, -881.9, -3075.4},
    {4708.7, -883.6, -3067.9},
    {4716.0, -885.8, -3061.6},
    {4723.3, -887.9, -3057.4}
  ]
  @floor -881.84

  # The six pens: the panel's and the gate's captured places, the gate's facing and its prop in the client's map, the
  # middle of the pen, and the way from the gate.
  @pens [
    %{
      panel: {4664.879, -3079.58},
      gate: {4665.12, -881.839, -3084.125},
      yaw: -1.570797,
      prop: 911_644,
      middle: {4658.7, @floor, -3084.4},
      way: [{4667.2, @floor, -3083.5}, {4668.5, @floor, -3076.0} | @west_way]
    },
    %{
      panel: {4663.58, -3115.88},
      gate: {4658.688, -881.8391, -3115.738},
      yaw: -3.141593,
      prop: 911_648,
      middle: {4658.0, @floor, -3124.4},
      way: [
        {4659.5, @floor, -3112.5},
        {4664.0, @floor, -3103.0},
        {4669.5, @floor, -3093.0} | @west_way
      ]
    },
    %{
      panel: {4688.94, -3114.73},
      gate: {4684.338, -881.839, -3115.046},
      yaw: 0.006928749,
      prop: 918_913,
      middle: {4684.6, @floor, -3110.0},
      way: [
        {4684.3, @floor, -3118.0},
        {4677.0, @floor, -3118.5},
        {4671.4, @floor, -3103.5},
        {4671.2, @floor, -3093.8} | @west_way
      ]
    },
    %{
      panel: {4690.59, -3078.96},
      gate: {4690.874, -881.839, -3083.399},
      yaw: -1.570797,
      prop: 911_641,
      middle: {4684.2, @floor, -3082.3},
      way: [{4693.5, @floor, -3082.5} | @east_way]
    },
    %{
      panel: {4702.7, -3091.89},
      gate: {4702.316, -881.839, -3096.671},
      yaw: 1.570797,
      prop: 911_654,
      middle: {4709.6, @floor, -3095.4},
      way: [{4700.3, @floor, -3095.8}, {4699.8, @floor, -3089.0} | @east_way]
    },
    %{
      panel: {4704.28, -3115.41},
      gate: {4708.858, -881.839, -3115.102},
      yaw: -3.141593,
      prop: 911_652,
      middle: {4709.7, @floor, -3122.5},
      way: [
        {4708.0, @floor, -3111.5},
        {4697.1, @floor, -3103.9},
        {4695.0, @floor, -3093.8},
        {4695.9, @floor, -3085.1} | @east_way
      ]
    }
  ]
  @in_pen 6.0

  @alarm_light 23_352
  @alarm_sentry 23_357
  # As the camp's other sentries were captured; the row says 15 to 18.
  @sentry_level 17
  # The light goes after 10 s, a sentry nobody fights after a minute.
  @light_ms 10_000
  @sentry_ms 60_000

  @kendra_way [
    {4743.0, @floor, -3181.5},
    {4737.0, @floor, -3171.0},
    {4732.3, @floor, -3158.9},
    {4721.9, @floor, -3157.9},
    {4706.9, @floor, -3149.1}
  ]

  @doc "The six pens: panel and gate as captured, the middle of the pen and the way its captives run."
  def pens, do: @pens

  @doc "Is a press refused before its cast? The panel of a pen the player has open answers them no more."
  def refuses_unit?(player, unit, %{open: open}), do: is_map_key(open, {player, unit})
  def refuses_unit?(_player, _unit, _state), do: false

  # `open`: the pens each player opened, `%{{player, panel} => the captives who were in it}`. `alarms`: the panels at which
  # a failed hack of the player's has brought its sentry, for as long as the sentry has. `freed`: who has opened Kendra's
  # cage, which stays in view: her scene plays once.
  @impl true
  def on_load(_ctx), do: {[], %{open: %{}, alarms: %{}, freed: %{}}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @panel, guid: panel} = unit, kind, ctx)
      when kind in [:activate, :plain] do
    s = state(ctx)

    with true <- Context.quest_state(ctx, player, @quest) in @on_quest,
         false <- is_map_key(s.open, {player, panel}),
         %{} = pen <- pen_of(unit) do
      captives = captives_in(ctx, pen)

      {[in_use(player, panel, true), {:timer, {:shut, player, panel}, @open_ms}] ++
         open_gate(player, unit, pen) ++ run_out(player, panel, pen, captives),
       put_in(s.open[{player, panel}], Enum.map(captives, & &1.guid))}
    else
      _ -> :ok
    end
  end

  def on_activate(%{guid: player}, %{creature_id: @cage} = cage, kind, ctx)
      when kind in [:activate, :plain] do
    s = state(ctx)

    if Context.quest_state(ctx, player, @quest) in @on_quest and not is_map_key(s.freed, player),
      do: {free_kendra(ctx, player, cage), put_in(s.freed[player], true)},
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:run, tag}, way, _ctx),
    do: [{:move_path, {:spawned, tag}, way, @run_speed}, {:timer, {:gone, tag}, run_ms(way)}]

  def on_timer({:swap, player, panel}, _data, ctx),
    do:
      for(
        captive <- Map.get(state(ctx).open, {player, panel}, []),
        do: {:hide_from, player, captive}
      )

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:idle, {:sentry, player, panel} = tag} = name, _data, ctx) do
    s = state(ctx)
    over = %{s | alarms: Map.delete(s.alarms, {player, panel})}
    living = living(ctx, tag)

    cond do
      # (its body decays as any other)
      living == [] -> {[], over}
      Enum.any?(living, & &1.in_combat?) -> [{:timer, name, @sentry_ms}]
      true -> {[{:despawn, {:spawned, tag}}], over}
    end
  end

  def on_timer({:shut, player, panel}, _data, ctx), do: shut(state(ctx), [{player, panel}])
  def on_timer(_name, _data, _ctx), do: :ok

  # Dropped: the pens are shut again. (Handed in, they stay as they are until their time.)
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, nil, _old, ctx),
    do: drop(ctx, player)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Back in the zone within the time of a pen the player opened: it is open and empty still, unless the quest was dropped
  # meanwhile.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    pens = pens_of(ctx, player)

    if Context.quest_state(ctx, player, @quest) in [@completed | @on_quest] do
      for {_player, panel} = key <- pens,
          %{} = unit <- [Context.creature(ctx, panel)],
          %{} = pen <- [pen_of(unit)],
          action <-
            [{:despawn, {:spawned, {:gate, player, panel}}}] ++
              open_gate(player, unit, pen) ++
              for(captive <- state(ctx).open[key], do: {:hide_from, player, captive}),
          do: action
    else
      drop(ctx, player)
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # Told by the panel's own script below. The light comes with every failed hack, the sentry once a minute for each player
  # at each panel, dead or alive.
  @impl true
  def on_signal(:hack_failed, {player, panel}, ctx) do
    s = state(ctx)
    key = {player, panel}

    with true <- Context.quest_state(ctx, player, @quest) in @on_quest,
         false <- is_map_key(s.open, key),
         %{} = unit <- Context.creature(ctx, panel),
         %{way: [outside | _]} <- pen_of(unit) do
      if is_map_key(s.alarms, key),
        do: light(ctx, key, unit),
        else: {light(ctx, key, unit) ++ sentry(key, outside), put_in(s.alarms[key], true)}
    else
      _ -> :ok
    end
  end

  # Who comes back to the panel of a pen they opened is not offered it: the client was told so for the unit it had then.
  def on_signal(:at_panel, {player, panel}, ctx) do
    if is_map_key(state(ctx).open, {player, panel}), do: [in_use(player, panel, true)], else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp pens_of(ctx, player),
    do: for({{^player, _panel} = key, _captives} <- state(ctx).open, do: key)

  defp pen_of(%{position: {x, _y, z}}),
    do: Enum.find(@pens, fn %{panel: {px, pz}} -> abs(px - x) < 1.0 and abs(pz - z) < 1.0 end)

  # Lit (State1 of its model), as the alarm lights whose Creature2 rows give an animation are.
  defp light(ctx, {player, panel}, unit) do
    tag = {:alarm, player, panel}

    if Context.spawned(ctx, tag) == [],
      do: [
        {:spawn, @alarm_light, unit.position,
         %{
           tag: tag,
           level: unit.level,
           keep_height: true,
           stand_state: ServerEntityStandState.state1()
         }},
        {:timer, {:gone, tag}, @light_ms}
      ],
      else: []
  end

  defp sentry({player, panel}, outside) do
    tag = {:sentry, player, panel}

    [
      {:spawn, @alarm_sentry, outside, %{tag: tag, level: @sentry_level}},
      {:set_flags, {:spawned, tag}, %{no_loot: true, no_experience: true}},
      {:engage, {:spawned, tag}, player},
      {:timer, {:idle, tag}, @sentry_ms}
    ]
  end

  # The nearest to the gate first. (Not the copies that run for another player who hacked the panel a moment ago.)
  defp captives_in(ctx, pen) do
    copies = ctx.spawned |> Map.values() |> List.flatten()

    ctx
    |> Context.creatures_in_range(pen.middle, @in_pen)
    |> Enum.filter(&(&1.creature_id in @captives and &1.guid not in copies))
    |> Enum.sort_by(&Context.distance(&1.position, pen.gate))
  end

  # A gate of the player's own, bound to the map's: the client draws it in place of that one, shut, and swings it open.
  defp open_gate(player, %{guid: panel, level: level}, pen) do
    tag = {:gate, player, panel}

    [
      {:spawn, @gate, pen.gate,
       %{
         tag: tag,
         only_for: player,
         door: true,
         yaw: pen.yaw,
         level: level,
         display_info: @gate_display,
         active_prop_id: pen.prop,
         keep_height: true
       }},
      {:door, {:spawned, tag}, :open}
    ]
  end

  # A copy of the player's own takes each captive's place. The client shows it about 0.6 s after it is sent and fades what
  # it is told to take away over 0.6 s: the captives go in between, and by the time the copies run nobody is left behind.
  defp run_out(player, panel, pen, captives) do
    swap = {:timer, {:swap, player, panel}, @swap_ms}

    runs =
      for {captive, i} <- Enum.with_index(captives),
          tag = {:captive, player, panel, i},
          action <- [
            {:spawn, captive.creature_id, captive.position,
             %{
               tag: tag,
               only_for: player,
               yaw: yaw(captive),
               display_info: captive.display_info,
               outfit_info: @captive_outfit,
               faction: captive.faction,
               level: captive.level
             }},
            {:set_flags, {:spawned, tag}, %{passive: true}},
            {:timer, {:run, tag}, @first_ms + i * @next_ms, [through(pen) | pen.way]}
          ],
          do: action

    [swap | runs]
  end

  # The middle of the gate, on the floor.
  defp through(%{gate: {x, _y, z}}), do: {x, @floor, z}

  defp free_kendra(ctx, player, cage) do
    tag = {:kendra, player}

    caged =
      Enum.find(Context.creatures_in_range(ctx, cage.position, 3.0), &(&1.creature_id == @caged))

    from = caged || cage

    [
      {:spawn, @kendra, from.position,
       %{
         tag: tag,
         only_for: player,
         yaw: yaw(from),
         level: from.level,
         display_info: caged && caged.display_info,
         outfit_info: @kendra_outfit,
         keep_height: true
       }},
      {:set_flags, {:spawned, tag}, %{passive: true}},
      {:say, {:spawned, tag}, {:text_id, @thanks}},
      {:talking_head, player, {:text, @ranix_call, @ranix}},
      {:timer, {:run, tag}, @kendra_ms, @kendra_way}
    ]
  end

  # The quest is gone: the pens are shut, and nobody runs on beside the captives who are back.
  defp drop(ctx, player) do
    tag = {:kendra, player}
    {actions, s} = shut(state(ctx), pens_of(ctx, player))

    {actions ++
       [{:cancel_timer, {:run, tag}}, {:cancel_timer, {:gone, tag}}, {:despawn, {:spawned, tag}}],
     %{s | freed: Map.delete(s.freed, player)}}
  end

  defp shut(s, pens) do
    actions =
      for {player, panel} = key <- pens,
          is_map_key(s.open, key),
          action <-
            [
              {:cancel_timer, {:shut, player, panel}},
              {:cancel_timer, {:swap, player, panel}},
              {:despawn, {:spawned, {:gate, player, panel}}},
              in_use(player, panel, false)
            ] ++
              stop_runners(player, panel, s.open[key]) ++
              for(captive <- s.open[key], do: {:show_to, player, captive}),
          do: action

    {actions, %{s | open: Map.drop(s.open, pens)}}
  end

  # Those still on their way as the quest is dropped.
  defp stop_runners(player, panel, captives) do
    for i <- 0..(length(captives) - 1)//1,
        tag = {:captive, player, panel, i},
        action <- [
          {:cancel_timer, {:run, tag}},
          {:cancel_timer, {:gone, tag}},
          {:despawn, {:spawned, tag}}
        ],
        do: action
  end

  defp in_use(player, panel, used?),
    do: {:packet, player, %ServerUnitInUse{unit_id: panel, in_use: used?}}

  defp run_ms([first | rest]) do
    {length, _} =
      Enum.reduce(rest, {0.0, first}, fn p, {sum, from} ->
        {sum + Context.distance(from, p), p}
      end)

    # (and the way to the first point, at most 9 m inside a pen)
    round(1_000 * (length + 9.0) / @run_speed)
  end

  defp living(ctx, tag),
    do:
      for(
        guid <- Context.spawned(ctx, tag),
        %{alive?: true} = unit <- [Context.creature(ctx, guid)],
        do: unit
      )

  defp yaw(%{rotation: {yaw, _, _}}), do: yaw
  defp yaw(_unit), do: 0.0

  defmodule Panel do
    @moduledoc "A Fence Control Panel (22429): a failed hack, and who comes near, are told to the map script."
    use BezgelorWorld.Script, creature: 22_429, range: 30.0

    @impl true
    def on_enter_range(%{type: :player, guid: player}, ctx),
      do: [{:signal, :map, :at_panel, {player, owner(ctx).guid}}]

    def on_enter_range(_entity, _ctx), do: :ok

    @impl true
    def on_interaction_failed(%{guid: player}, %{guid: panel}, _spell4_id, _ctx),
      do: [{:signal, :map, :hack_failed, {player, panel}}]
  end
end
