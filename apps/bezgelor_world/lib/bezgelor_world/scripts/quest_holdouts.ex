defmodule BezgelorWorld.Scripts.QuestHoldouts do
  @moduledoc """
  Starts the quest steps that are a holdout (`BezgelorData.QuestHoldouts`), each as its record says: a unit used or
  talked to, or the quest accepted. The first were "Defend the Gate" when the quest is
  accepted, "Ravenous Dusk" when the charge is used, "Gallow's Departed" when Chronicler Holt is talked to, the two of
  "Last One In, Shut the Door" when their console is used, "The Lifeblood Pool" when Alchemist Polovic is talked to,
  "Striking Morale" when the Crimson Legion Battle Flag is used, "Terminated!" when the Eldan Power Controller is,
  "Rowsdower at Stake" when the Hitching Post is, "Gruesome Secrets" when the corpse beside Agent Marcus is
  investigated, "Treacherous Territory" when the poisoned spirit-walker is examined, which also plays its cutscene,
  "Trial of Strength" when the sword is grasped, "Yatish's Ultimatum" when the banner is planted, "Artemis Pinned"
  and "Walking into a Trap" when the lost datachron is used, "Recognition of Faith" when the Provisions are collected,
  "The Justice Assembly" when Judge Kain is talked to, after the cutscene that plays on the talk,
  the three of "Sanctuary Enshrined" when their stone is used, "Dark Moodie Magic" when the Altar Focus is used,
  "In Too Deep" when the Locked Cryo Pod is unlocked, "Blademother's Refuge" when the Torine Trialstone is used,
  "Stop the Scouts" when the Perimeter Alarm is investigated, which also brings what the scouts come out of (`props`),
  "Breaking and Entering" when the Data Terminal in the informant's house is accessed,
  "Come Out and Play" when the Luring Flare aboard the crashed ship is ignited, "Welcoming Committee" when the
  Platform Control Panel is activated, which also sends the constructs out of the pod (`deliveries`),
  "Frozen Dinners" when the Signal Flare is used, "Electrical Disturbance" after the World Destroyer Control Panel is
  used, not at once (its record's `after_ms`, 2.75 s; until that is over neither another use nor a player at its place
  starts it),
  "A Rose Forgotten" when the last of her journals is read,
  "Darkspur Karaoke" when the step before it is done (the song: `BezgelorWorld.Scripts.DarkspurKaraoke`). The run is `BezgelorWorld.Scripts.PathHoldout`, one for a step at a time,
  loaded under `{:quest_holdout, objective_id}`: it takes in the players on the step who are near, and does the step for
  them when the last wave has come and every attacker is beaten (dead, or gone after it gave up) or the last wave's `boss` is dead, or, for a timed one ("Striking Morale", "Terminated!"),
  when its time is up; the victory takes the auras its record names (`auras_off`) off them ("Rowsdower Rounded Up"), and
  a player of this map loses them when the quest is turned in or dropped.

  A unit with a step of its own starts it when that step is the one to do, or once it is done and the holdout's is open
  (a run that was lost); one with none ("Gallow's Departed") when the holdout's step is open. A unit whose step is not
  open yet starts nothing, though the holdout's own step is open from the accept
  ("Rowsdower at Stake": the post before any Rowsdower is rounded up).

  A player on the step who is alive at its place (`return_range/0`) starts it too, `retry_ms/0` after the last one ended
  at the earliest: one that was lost or left, or one that has not run for that player yet (say the quest was taken far
  from the place). Where it starts with a unit, the step of the quest that names that unit must be done for that player
  ("Ravenous Dusk": armed the charge; "The Lifeblood Pool": spoke with Alchemist Polovic; "Gruesome Secrets":
  investigated the corpse), and where it starts with a step, that one ("Darkspur Karaoke": sang). No recording shows
  such a start: that is designed, as is the range. Where using the unit does no other step of the quest ("Gallow's
  Departed", "Striking Morale", "Treacherous Territory", "Trial of Strength", "Yatish's Ultimatum", the two datachrons,
  "Sanctuary Enshrined", "Blademother's Refuge", "Frozen Dinners", "Stop the Scouts", "Rescuing the Chief Mineralogist"),
  using it again starts one.

  It is bound to worlds 22, 51, 1061, 1658 and 2997; in a world with no record it does nothing.

  A unit used out of its turn (the second console before the first one's attackers are dead) starts nothing, nor does
  another unit of the creature where the step has a place of its own (`BezgelorWorld.Quest.StepPlaces`: the last of the
  four journals of "A Rose Forgotten").

  A unit of the record's `followers` that a player on the step uses (the cast of the step's quest ability: "Rowsdower
  Roundup") gets them a follower in its place, seen by them alone, up to as many as the run defends. A follower walks
  after its player, each next one after the one before it (to `follow_m/0` from them once `follow_again_m/0` away), and
  is put 3 m from them when left far behind. When a run starts, its players' followers go, and units of the run, which
  everybody sees, come from where they stood; a player's followers also go at a victory, the turn-in or a drop, and when
  the player leaves the zone.

  It also has what is said outside a run (`BezgelorData.QuestHoldouts`): the lines at the accept, those to a player on the step who comes
  within that range (`retry_ms/0` after they were last said at the earliest), those after the victory, what somebody of
  the scene mutters while a player whose step is not done is within that range, and the people of the scene leaving their
  poses. Who runs for safety at a victory (`escape`: the Chief Mineralogist, who is talked to for it) starts nothing on
  the way.

  With a use that starts it later (`after_ms`) come the lines on it (`used`) and what flies over (`flyover`): the call and
  the ship of "Supply Drop" (7443, 7442), whose two flares have a holdout each. Winning one does the other's steps too
  (`also_does`). So does a cutscene (`@cutscenes`) where there is such a wait ("The Justice Assembly"): everybody alive
  on the step within 60 m as the wait begins sees it, who uses the unit up to 10 s later can see it too (the holdout
  then begins that much later), and it begins at once when everybody who sees it has skipped it. Without a wait the cutscene
  comes as the holdout begins.

  A record's `public_event` is in the tracker of its players from the use on (`Zone.PublicEvents`), and ends as the
  holdout does, or at its own time limit if that comes first.

  A player whose client can still be on the loading screen (`BezgelorWorld.Zone.Arrival`) does not start one by standing
  at its place.
  """
  use BezgelorWorld.Script, map: [22, 51, 1061, 1658, 2997]

  alias BezgelorCore.Spline
  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{ServerSpellVisualEffectRemoveList, ServerSpellVisualListAdd, ServerStoryPanelCustomShow, ServerUnitInUse}
  alias BezgelorWorld.Cinematic.{JudgeKainLosesAnArm, TreacherousTerritory}
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, StepPlaces}
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.PathHoldout

  @accepted 1
  @achieved 2
  @check_ms 2_000
  # How long after the use the cutscene comes that plays before a holdout: the screen goes black meanwhile. Its first
  # picture is there some 0.4 s later, 2.1 s after the talk as in the recording of "The Justice Assembly".
  @scene_ms 1_700
  # When the screen is black: the units that the cutscene's actors stand in for go (the client fades them out in 0.6 s).
  @black_ms 1_100
  # Who uses the unit up to this long after another one has opened the wait can still get the cutscene, and the holdout
  # then waits for theirs; later than that they get the holdout without it (our choice).
  @late_ms 10_000
  # ChatChannelType NPCSay
  @npc_say 20
  @return_range 20.0
  @retry_ms 10_000
  # (how long a story panel stays: "Recognition of Faith", 4.9 s in its recording)
  @panel_ms 5_000
  # The cutscene a holdout starts with, by its objective.
  @cutscenes %{6634 => JudgeKainLosesAnArm, 10_251 => TreacherousTerritory}
  # (nearer than this to its place, a unit that walked during a run has not left it)
  @home_m 0.5
  # (who got away sets off for home this long after the step is done, out of its players' view by then)
  @return_ms 1_000
  # (who is there from the start stands at its place; two holdouts lie farther apart)
  @onlooker_m 10.0
  # Who follows a player (`followers`): looked at every half second, brought to 3 m from the player, or from the one
  # before it, once 5 m away, at the distances and speed of the captive of "Show and Tell" (designed).
  @follow_ms 500
  @follow_m 3.0
  @follow_again_m 5.0
  @follower_speed 9.0
  # (one left farther behind, by a teleport or a mount, is put 3 m from there at the next look)
  @follow_far_m 40.0
  # The machine of `deliveries` and the `props`: an entity of type Simple, as the captured Spawner Pods are (43013,
  # 51907); the machine's StandStates State0 and State1.
  @simple 10
  @closed 3
  @open 4

  def return_range, do: @return_range
  def retry_ms, do: @retry_ms
  def follow_m, do: @follow_m
  def follow_again_m, do: @follow_again_m

  @doc "The players near the holdout whose quest is on its step, alive."
  @spec players(Context.t(), QuestHoldouts.t(), float()) :: [non_neg_integer()]
  def players(ctx, holdout, range) do
    for %{guid: guid} <- Context.players_in_range(ctx, holdout.position, range),
        on_step?(ctx, guid, holdout),
        do: guid
  end

  @doc "Is the holdout's step the player's to do: its quest accepted, the steps it waits for done, itself not?"
  @spec on_step?(Context.t(), non_neg_integer(), QuestHoldouts.t()) :: boolean()
  def on_step?(ctx, guid, holdout), do: active?(ctx, guid, holdout, step(holdout))

  @doc """
  The action that says a line of a holdout: in the chat and over the head, or the bubble alone; or, to the players in its
  `to`, the Datachron call of a line that names a CommunicatorMessages row (`message`), the story panel of one that names
  a panel's text (`panel`), a communicator pop-up with the speaker's portrait (`talking_head`), or a chat line under a
  name (`name`, a text id), said by no unit. A creature's line, in the chat and over the head or as a bubble, is said by
  every living unit of the creature, or by the units it names (`by`: the winners' copies).
  """
  def say(%{message: message} = line) when is_integer(message),
    do: {:talking_head, Map.get(line, :to, []), {:message, message}}

  def say(%{panel: text_id} = line) when is_integer(text_id),
    do: {:packet, Map.get(line, :to, []), ServerStoryPanelCustomShow.new(:default, text_id, duration_ms: @panel_ms)}

  def say(%{name: name} = line) when is_integer(name) do
    {:packet, Map.get(line, :to, []),
     %ServerChat{channel_type: @npc_say, from_name: text(name), text: text(line.text_id), unit_id: 0}}
  end

  def say(%{talking_head: true} = line),
    do: {:talking_head, Map.get(line, :to, []), {:text, line.text_id, line.creature_id}}

  def say(%{bubble: true} = line),
    do: {:say, speaker(line), {:line, line.text_id}}

  def say(line), do: {:say, speaker(line), {:text_id, line.text_id}}

  defp text(id) do
    case BezgelorData.get_text(id) do
      {:ok, text} -> text
      _ -> ""
    end
  end

  defp speaker(line), do: Map.get(line, :by, {:creature_id, line.creature_id})

  @doc """
  A line of holdout `h`, to be said by the one at this place where it is by somebody who is there from its start
  (`leavers`): the same creature can be at another holdout too (Tender Kaiya at two of her stones, for different players).
  """
  @spec by_onlooker(map(), map(), Context.t()) :: map()
  def by_onlooker(line, h, ctx) do
    case Enum.find(Map.get(h, :leavers, []), &(&1.on == :start and &1.creature_id == line.creature_id)) do
      %{at: at} ->
        units = for u <- Context.creatures(ctx, line.creature_id), Context.distance(u.position, at) <= @onlooker_m, do: u.guid
        # (the scenery can have one there too, for other players: the one these players are sent says it)
        sent? = fn unit -> Enum.any?(List.wrap(line[:to]), &(not Context.unseen?(ctx, &1, unit))) end
        Map.put(line, :by, Enum.find(units, List.first(units, []), sent?))

      nil ->
        line
    end
  end

  @impl true
  def on_load(ctx) do
    holdouts = QuestHoldouts.in_world(ctx.world_id)
    # (a world without one has nothing to check)
    timers = if holdouts == [], do: [], else: [{:timer, :check, @check_ms}]

    looks =
      for %{look: %{idle: idle}} = h <- holdouts,
          do: {:keep_stand_state, {:creature_id, QuestHoldouts.starter(h)}, idle}

    # (loaded anew while somebody was away from their place: the timer that would have sent them home is gone)
    back =
      for h <- holdouts,
          walker <- h.walks ++ List.wrap(h.escape),
          do: {:timer, {:go_back, h.objective_id, walker.creature_id}, @return_ms, walker.speed}

    {timers ++ looks ++ back,
     %{
       ended: %{},
       near: %{},
       greeted: %{},
       mutters: %{},
       waiting: MapSet.new(),
       away: MapSet.new(),
       scenes: %{},
       won: MapSet.new()
     }}
  end

  @impl true
  def on_quest_state_change(%{guid: guid}, quest_id, @accepted, _old, ctx) do
    for %{quest_id: ^quest_id} = h <- QuestHoldouts.in_world(ctx.world_id),
        action <- lines(h, :accept, [guid]) ++ if(h.start == :accept, do: start(ctx, h, guid), else: []),
        do: action
  end

  # The auras a victory takes off ("Rowsdower Rounded Up") also go when the quest is turned in or dropped: a player
  # taken into another player's run before the round-up has no victory after it.
  def on_quest_state_change(%{guid: guid}, quest_id, new, _old, ctx) when new != @achieved do
    for %{quest_id: ^quest_id} = h <- QuestHoldouts.in_world(ctx.world_id),
        action <-
          for(spell <- h.auras_off, do: {:remove_aura, guid, spell}) ++ dismiss(ctx, h, guid),
        do: action
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  # An earlier step done starts it ("Darkspur Karaoke": the song is over). (A player who is dead then starts it as they
  # come back: `:check`.)
  @impl true
  def on_objective_update(%{guid: guid}, quest_id, index, _progress, ctx) do
    for %{quest_id: ^quest_id, start: {:step, _}} = h <- QuestHoldouts.in_world(ctx.world_id),
        unit_step(h) == index,
        done?(ctx, guid, h, index),
        # (and its own step still to do: `/c quest complete` does both at once)
        on_step?(ctx, guid, h),
        match?(%{alive?: true}, Context.player(ctx, guid)),
        action <- start(ctx, h, guid),
        do: action
  end

  # (the use may not be counted yet when this runs)
  @impl true
  def on_activate(%{guid: guid}, %{creature_id: creature_id} = unit, kind, ctx) do
    s = state(ctx)

    begun =
      for %{start: {how, ^creature_id}} = h <- QuestHoldouts.in_world(ctx.world_id),
          kind in kinds(how),
          not StepPlaces.elsewhere?(h.objective_id, unit[:position]),
          in_turn?(ctx, guid, h),
          h.objective_id not in s.away,
          do: h

    {later, now} = Enum.split_with(begun, &(&1.start_after_ms > 0))
    starts = for h <- now, action <- start(ctx, h, guid), do: action

    # (one that is on already, or about to begin, is not begun again)
    begins = for %{objective_id: id} = h <- later, id not in s.waiting, not Context.running?(ctx, {:quest_holdout, id}), do: h

    {joins, s} = Enum.flat_map_reduce(later, s, &join(ctx, &2, &1, guid))
    {waits, s} = open_all(ctx, s, for(h <- begins, do: {h, guid}))
    {starts ++ joins ++ waits ++ round_up(ctx, guid, unit, kind), s}
  end

  # A unit the player rounds up ("Rowsdower at Stake": the quest's ability, an Activate) becomes one that follows them,
  # for them alone: the zone takes the used unit out of their view. Up to as many as the holdout defends, while its
  # step is theirs to do.
  defp round_up(ctx, guid, %{creature_id: creature_id, position: at}, kind)
       when kind in [:activate, :plain] do
    for %{followers: %{of: of}} = h <- QuestHoldouts.in_world(ctx.world_id),
        creature_id in of,
        on_step?(ctx, guid, h),
        n = length(followers(ctx, h, guid)),
        n < max(length(h.defend), 1),
        tag = {:follower, h.objective_id, guid, n},
        action <-
          follower(h, at, tag, guid) ++
            if(n == 0, do: [{:timer, {:follow, h.objective_id, guid}, @follow_ms}], else: []),
        do: action
  end

  defp round_up(_ctx, _guid, _unit, _kind), do: []

  # A follower: seen by its player alone, at its Creature2 level (without one a spawn looks through the zone's creatures
  # for a captured level), under the round-up's mark (46151 on the Rowsdower, as the retail target frame shows: the Proxy
  # of Rowsdower Roundup casts it at the Rowsdower, targetFlags 2).
  defp follower(%{followers: %{as: as} = f}, at, tag, guid) do
    [{:spawn, as, at, %{tag: tag, only_for: guid, level: CreatureProperties.level(as)}}] ++
      if(aura = f[:aura], do: [{:apply_aura, {:spawned, tag}, aura}], else: [])
  end

  # The units following a player for a holdout, in the order they were rounded up.
  defp followers(ctx, h, guid), do: for({_n, unit} <- numbered_followers(ctx, h, guid), do: unit)

  defp numbered_followers(ctx, %{objective_id: objective_id} = h, guid) do
    for n <- 0..(max(length(h.defend), 1) - 1)//1,
        unit <- Context.spawned(ctx, {:follower, objective_id, guid, n}),
        do: {n, unit}
  end

  defp dismiss(ctx, h, guid), do: for(unit <- followers(ctx, h, guid), do: {:despawn, unit})

  # How the client says that a unit was used, or talked to.
  defp kinds(:use), do: [:activate, :plain]
  defp kinds(:talk), do: [:interact, :activate, :plain]

  @impl true
  def on_timer(:check, _data, ctx) do
    s = state(ctx)

    here =
      for h <- QuestHoldouts.in_world(ctx.world_id),
          do: {h, Enum.filter(players(ctx, h, @return_range), &past_loading?(ctx, &1))}

    due =
      for {h, guids} <- here,
          h.objective_id not in s.waiting,
          rested?(s.ended[h.objective_id], now(ctx)),
          guid = Enum.find(guids, &begun?(ctx, &1, h)),
          not Context.running?(ctx, {:quest_holdout, h.objective_id}),
          do: {h, guid}

    {opened, plain} = Enum.split_with(due, fn {h, _guid} -> opening?(h) end)

    plain = for {h, guid} <- plain, action <- start(ctx, h, guid), do: action
    {opens, s} = open_all(ctx, s, opened)

    # (nobody is greeted while the holdout runs, nor within `@retry_ms` of the last greeting, whoever it was for)
    greeted =
      for {h, guids} <- here,
          guids -- Map.get(s.near, h.objective_id, []) != [],
          not Context.running?(ctx, {:quest_holdout, h.objective_id}),
          rested?(s.greeted[h.objective_id], now(ctx)),
          do: h

    greetings = for {h, guids} <- here, h in greeted, action <- lines(h, :approach, guids), do: action
    near = for {h, [_ | _] = guids} <- here, into: %{}, do: {h.objective_id, guids}
    said = for h <- greeted, into: s.greeted, do: {h.objective_id, now(ctx)}
    {muttered, mutters} = mutter(ctx, s.mutters)

    {[{:timer, :check, @check_ms} | opens ++ plain ++ greetings ++ muttered ++ trackers(ctx, s)],
     %{s | near: near, greeted: said, mutters: mutters}}
  end

  # The screen is black, and the units are gone that its actors stand in for: the cutscene.
  def on_timer({:scene, objective_id, guid}, _data, ctx) do
    s = state(ctx)
    h = QuestHoldouts.get(objective_id)

    case s.scenes[objective_id] do
      %{black: black} = scene ->
        {cutscene(h, [guid]), put_in(s.scenes[objective_id], %{scene | black: List.delete(black, guid)})}

      nil ->
        [{:fade_end, guid}]
    end
  end

  def on_timer({:black, objective_id, guid}, _data, ctx), do: hide(ctx, QuestHoldouts.get(objective_id), [guid], :hide_from)

  # Who is there from the start on, where that is not at once (`shown_after_ms`).
  def on_timer({:onlookers, objective_id}, _data, ctx) do
    if Context.running?(ctx, {:quest_holdout, objective_id}), do: appear(QuestHoldouts.get(objective_id)), else: :ok
  end

  # The victory counts for the step (`done_after_ms`): what stood there before is shown again after it, where the step
  # leaves it in view.
  def on_timer({:done, objective_id, guid}, _data, ctx) do
    s = state(ctx)
    {done(ctx, objective_id, guid), %{s | won: MapSet.delete(s.won, {objective_id, guid})}}
  end

  # One that begins some time after its unit was used (`start_after_ms`). If who used it is not there any more, dead or
  # has dropped the quest, it begins for another one who saw its cutscene, or the check starts it for the next player.
  def on_timer({:begin, objective_id}, guid, ctx) do
    s = state(ctx)
    h = QuestHoldouts.get(objective_id)

    audience = if scene = s.scenes[objective_id], do: scene.audience, else: []
    ready = players(ctx, h, Holdout.join_range())

    starter =
      if audience == [],
        do: if(match?(%{alive?: true}, Context.player(ctx, guid)) and on_step?(ctx, guid, h), do: guid),
        else: Enum.find([guid | audience], &(&1 in ready))

    starts = if starter, do: start(ctx, h, starter), else: []

    # (nobody to begin it for: what was announced goes from the trackers)
    ends = if starts == [] and not Context.running?(ctx, {:quest_holdout, objective_id}), do: event_over(h, :reset), else: []

    # (the run hides them from who takes part)
    shown = hide(ctx, h, audience, :show_to)

    {shown ++ starts ++ ends, %{s | waiting: MapSet.delete(s.waiting, objective_id), scenes: Map.delete(s.scenes, objective_id)}}
  end

  # (a greeting stops when the holdout starts)
  def on_timer({:line, objective_id, _index}, line, ctx) do
    if line.on == :approach and Context.running?(ctx, {:quest_holdout, objective_id}),
      do: :ok,
      else: [line |> by_onlooker(QuestHoldouts.get(objective_id), ctx) |> say()]
  end

  # (they keep them when the next one has begun)
  def on_timer({:stand_up, objective_id, creature_id}, spell, ctx) do
    if Context.running?(ctx, {:quest_holdout, objective_id}),
      do: :ok,
      else: [{:remove_aura, {:creature_id, creature_id}, spell, :any}]
  end

  # Back to the place it was spawned at, and turned as it stood there; nothing when it has not left it (a run lost
  # before the walk).
  def on_timer({:go_back, objective_id, creature_id}, speed, ctx) do
    with false <- Context.running?(ctx, {:quest_holdout, objective_id}),
         [%{spawn_position: {_, _, _} = home} = unit | _] <- Context.creatures(ctx, creature_id),
         away when away > @home_m <- Context.distance(unit.position, home) do
      ms = max(round(1000 * away / speed), 1)
      front = front(home, unit.spawn_rotation)
      [{:move_to, {:creature_id, creature_id}, home, speed}, {:timer, {:home, objective_id, creature_id}, ms, front}]
    else
      _ -> :ok
    end
  end

  def on_timer({:home, objective_id, creature_id}, front, ctx) do
    if Context.running?(ctx, {:quest_holdout, objective_id}),
      do: :ok,
      else: [{:face, {:creature_id, creature_id}, front}]
  end

  def on_timer({:appear, objective_id, _creature_id}, {leaver, players}, ctx),
    do: appear(ctx, objective_id, leaver, Enum.filter(players, &Context.player(ctx, &1)))

  # The way of who comes in along a spline of the client's.
  def on_timer({:comer, objective_id, creature_id, player} = tag, {%{come_spline: spline} = leaver, _from, [to]}, _ctx)
      when is_integer(spline) do
    who = {:spawned, {:leaver, objective_id, creature_id, player}}
    [{:follow_spline, who, spline, leaver.speed}, {:timer, tag, spline_ms(spline, leaver.speed), {leaver, to, []}}]
  end

  # The next leg of who comes in, or up after a victory; there they turn to their `look`, and who is there from the start does
  # what it does there.
  def on_timer({:comer, objective_id, creature_id, player} = tag, {leaver, from, [to | way]}, _ctx) do
    who = {:spawned, {:leaver, objective_id, creature_id, player}}
    ms = max(round(1000 * Context.distance(from, to) / leaver.speed), 1)
    [{:move_to, who, to, leaver.speed}, {:timer, tag, ms, {leaver, to, way}}]
  end

  def on_timer({:comer, objective_id, creature_id, player}, {leaver, _from, []}, _ctx) do
    tag = {:leaver, objective_id, creature_id, player}

    # (at the height they stand at: `CreatureCombat.script_face/4` tilts a unit to a point higher or lower)
    turn =
      for %{look: {x, _, z}, at: {_, y, _}} <- [leaver], do: {:face, {:spawned, tag}, {x, y, z}}

    turn ++ if(leaver.on == :start, do: there(leaver, tag), else: [])
  end

  # Who comes in some time after the start (not once it is over).
  def on_timer({:enter, objective_id, creature_id}, leaver, ctx) do
    if Context.running?(ctx, {:quest_holdout, objective_id}),
      do:
        enter(leaver, {:leaver, objective_id, creature_id, :everybody}),
      else: :ok
  end

  # The next leg of who goes off after a victory (`leavers`), from the point the last one ended at, or the end of the way.
  def on_timer({:leaver, _objective_id, _creature_id, _player} = tag, {leaver, from, [leg | path]}, ctx) do
    {to, speed, wait_ms} = leg(leg, leaver)
    walk_ms = max(round(1000 * Context.distance(from, to) / speed), 1)

    [
      {:move_to, {:spawned, tag}, to, speed},
      {:timer, tag, walk_ms + Holdout.scale(wait_ms), {leaver, to, path}}
      | gait(ctx, tag, leaver.gait, walk_ms)
    ]
  end

  # (the visuals of the going first, where the recording shows them)
  def on_timer({:leaver, _objective_id, _creature_id, _player} = tag, {%{vanish: %{} = vanish} = leaver, from, []}, _ctx) do
    visuals = for id <- vanish.effects, do: {:visual_effect, {:spawned, tag}, id}
    visuals ++ [{:timer, tag, Holdout.scale(vanish.ms), {%{leaver | vanish: nil}, from, []}}]
  end

  def on_timer({:leaver, _objective_id, _creature_id, player} = tag, {leaver, _from, []}, _ctx) do
    step = if leaver.step, do: [{:advance_objective, player, leaver.step, 1}], else: []
    [{:despawn, {:spawned, tag}} | step]
  end

  # The way to safety (`escape`), and its end: the step that asks for it is done for the players of the victory.
  def on_timer({:escape, objective_id}, players, ctx) do
    %{escape: %{creature_id: creature_id, path: path, speed: speed}} =
      QuestHoldouts.get(objective_id)

    ms = walk_ms(ctx, creature_id, hd(path), speed) + way_ms(path, speed)

    [
      {:move_path, {:creature_id, creature_id}, path, speed},
      {:timer, {:escaped, objective_id}, ms, players}
    ]
  end

  def on_timer({:escaped, objective_id}, players, ctx) do
    %{escape: escape} = QuestHoldouts.get(objective_id)
    s = state(ctx)
    done = for player <- players, do: {:advance_objective, player, escape.objective_id, 1}
    back = {:timer, {:go_back, objective_id, escape.creature_id}, @return_ms, escape.speed}
    {done ++ [back], %{s | away: MapSet.delete(s.away, objective_id)}}
  end

  # The first follower is brought to 3 m from the player once 5 m away, each next one to 3 m from the one before it: all
  # behind the player, they would walk one line and stand in one spot. When the player is gone, so are they.
  def on_timer({:follow, objective_id, guid}, _data, ctx) do
    h = QuestHoldouts.get(objective_id)
    units = followers(ctx, h, guid)

    cond do
      units == [] ->
        :ok

      Context.player(ctx, guid) == nil ->
        for unit <- units, do: {:despawn, unit}

      true ->
        %{position: player_at} = Context.player(ctx, guid)

        {moves, _last} =
          Enum.flat_map_reduce(numbered_followers(ctx, h, guid), player_at, fn {n, unit}, ahead ->
            case Context.creature(ctx, unit) do
              %{position: at} -> follow(h, guid, n, unit, at, ahead)
              nil -> {[], ahead}
            end
          end)

        moves ++ [{:timer, {:follow, objective_id, guid}, @follow_ms}]
    end
  end

  # The next one comes out of the machine its players guard, while the holdout runs. Each has a tag and a timer of its
  # own, by the first number that nobody outside has: those of a run that ended are still on their way.
  def on_timer({:deliver, objective_id}, n, ctx) do
    if Context.running?(ctx, {:quest_holdout, objective_id}) do
      %{deliveries: d} = QuestHoldouts.get(objective_id)
      %{points: [from, to | _] = points, wait_ms: wait_ms} = Enum.at(d.lanes, rem(n, length(d.lanes)))
      creature_id = Enum.at(d.creatures, rem(n, length(d.creatures)))
      free = Enum.find(Stream.iterate(0, &(&1 + 1)), &(Context.spawned(ctx, {:delivery, objective_id, &1}) == []))
      tag = {:delivery, objective_id, free}

      [
        {:spawn, creature_id, from, Map.merge(%{tag: tag, keep_height: true}, facing(from, to))},
        {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}},
        {:timer, tag, max(Holdout.scale(wait_ms), 1), {tl(points), way_ms(points, d.speed), d.speed}},
        {:timer, {:deliver, objective_id}, Holdout.scale(d.every_ms), n + 1}
      ]
    else
      :ok
    end
  end

  def on_timer({:delivery, _objective_id, _number} = tag, {way, ms, speed}, _ctx),
    do: [{:move_path, {:spawned, tag}, way, speed}, {:timer, tag, ms, :there}]

  def on_timer({:delivery, _objective_id, _number} = tag, :there, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:flyover, _objective_id} = tag, {way, ms, speed}, _ctx),
    do: [{:move_path, {:spawned, tag}, way, speed}, {:timer, tag, ms, :there}]

  def on_timer({:flyover, _objective_id} = tag, :there, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:machine, _objective_id} = tag, {:come, machine}, _ctx),
    do: [{:visual_effect, {:spawned, tag}, machine.comes}, {:timer, tag, Holdout.scale(machine.opens_ms), :open}]

  def on_timer({:machine, _objective_id} = tag, :open, _ctx), do: [{:keep_stand_state, {:spawned, tag}, @open}]
  def on_timer({:machine, _objective_id} = tag, :gone, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:prop, _objective_id, _number} = tag, {:open, state}, _ctx),
    do: [{:keep_stand_state, {:spawned, tag}, state}]

  def on_timer({:prop, _objective_id, _number} = tag, {:shut, state, gone_ms}, _ctx),
    do: [{:keep_stand_state, {:spawned, tag}, state}, {:timer, tag, max(gone_ms, 1), :gone}]

  def on_timer({:prop, _objective_id, _number} = tag, :gone, _ctx), do: [{:despawn, {:spawned, tag}}]

  # (at the end of a walk)
  def on_timer({:gait_over, {:leaver, _objective_id, _creature_id, player}}, handles, _ctx),
    do: [{:packet, player, %ServerSpellVisualEffectRemoveList{effect_ids: handles}}]

  def on_timer(_name, _data, _ctx), do: :ok

  # What brings a follower behind who is `ahead` of it, and where it stands then.
  defp follow(h, guid, n, unit, {cx, cy, cz} = at, {px, py, pz} = ahead) do
    distance = Context.distance(at, ahead)
    k = @follow_m / max(distance, 0.1)

    cond do
      distance > @follow_far_m ->
        behind = {px, py, pz + @follow_m}
        {[{:despawn, unit} | follower(h, behind, {:follower, h.objective_id, guid, n}, guid)], behind}

      distance >= @follow_again_m ->
        behind = {px + (cx - px) * k, py + (cy - py) * k, pz + (cz - pz) * k}
        {[{:move_to, unit, behind, @follower_speed}], behind}

      true ->
        {[], at}
    end
  end

  # The run's last word (`PathHoldout`).
  @impl true
  def on_signal({:quest_holdout_ended, objective_id}, {result, players}, ctx) do
    state = state(ctx)
    h = QuestHoldouts.get(objective_id)
    lines = if result == :success, do: h |> by_copies(players) |> lines(:won, players), else: []

    rise =
      for pose <- h.poses,
          do: {:timer, {:stand_up, objective_id, pose.creature_id}, Holdout.scale(pose.rise_ms), pose.spell}

    back =
      for walk <- h.walks,
          do: {:timer, {:go_back, objective_id, walk.creature_id}, Holdout.scale(walk.back_ms), walk.speed}

    leave = if result == :success, do: go_off(h) ++ leave(ctx, h, players), else: gone(h, result)
    off = if result == :success, do: for(p <- players, spell <- h.auras_off, do: {:remove_aura, p, spell}), else: []
    # (who followed a player who came in later)
    gone = if result == :success, do: Enum.flat_map(players, &dismiss(ctx, h, &1)), else: []

    escape = if result == :success, do: escape(h, players), else: []
    away = if escape == [], do: state.away, else: MapSet.put(state.away, objective_id)

    tracked =
      event_over(h, case result do
        :success -> :success
        :script_cancel -> :reset
        _ -> :failure
      end)

    won = if result == :success and h.done_after_ms > 0, do: for(p <- players, do: {objective_id, p}), else: []
    later = for {id, p} <- won, do: {:timer, {:done, id, p}, Holdout.scale(h.done_after_ms), nil}

    {tracked ++ later ++ machine_leaves(h) ++
       props_leave(h) ++ leave ++ off ++ gone ++ lines ++ rise ++ back ++ escape,
     %{
       state
       | ended: Map.put(state.ended, objective_id, now(ctx)),
         away: away,
         won: MapSet.union(state.won, MapSet.new(won))
     }}
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp escape(%{escape: nil}, _players), do: []

  defp escape(%{escape: escape, objective_id: objective_id}, players),
    do: [{:timer, {:escape, objective_id}, Holdout.scale(escape.leave_ms), players}]

  # The holdout with the victory's lines of who appears for each winner said by those copies: only their player sees and
  # hears them. The unit of theirs in the world would say them to everybody else.
  defp by_copies(h, players) do
    copied = for %{on: :won} = leaver <- h.leavers, do: leaver.creature_id

    lines =
      for line <- h.lines do
        if line.on == :won and line.creature_id in copied,
          do: Map.put(line, :by, for(p <- players, do: {:spawned, {:leaver, h.objective_id, line.creature_id, p}})),
          else: line
      end

    %{h | lines: lines}
  end

  # Who appears after a victory, for each of its players alone, comes up where they have a way to (`come`), turns to
  # their `look` and goes off. They fight nobody and cannot be hurt: some are the other faction's (Dorian Walker in
  # "Artemis Pinned"). Creature2 has no prerequisite for who sees
  # them: without `only_for` everybody there would see every player's copy.
  defp leave(ctx, %{leavers: leavers, objective_id: objective_id}, players) do
    leavers
    |> Enum.filter(&(&1.on == :won))
    |> Enum.flat_map(fn
      %{appear_ms: 0} = leaver ->
        appear(ctx, objective_id, leaver, players)

      leaver ->
        [{:timer, {:appear, objective_id, leaver.creature_id}, Holdout.scale(leaver.appear_ms), {leaver, players}}]
    end)
  end

  # (`body`: who gets up where an attacker fell. The body goes for everybody; the copies are for the players of the
  # victory alone.)
  defp appear(ctx, objective_id, leaver, players) do
    bodies = if leaver.body, do: Context.bodies(ctx, leaver.body), else: []
    at = appears_at(leaver, List.last(bodies))
    [from | way] = leaver.come ++ [at]

    opts =
      for {key, value} <- [faction: leaver.faction, level: CreatureProperties.level(leaver.creature_id)],
          value != nil,
          into: facing(from, List.first(way) || leaver.look),
          do: {key, value}

    come =
      for player <- players,
          tag = {:leaver, objective_id, leaver.creature_id, player},
          comer = {:comer, objective_id, leaver.creature_id, player},
          action <- [
            {:despawn, {:spawned, tag}},
            {:spawn, leaver.creature_id, from, Map.merge(opts, %{tag: tag, only_for: player})},
            # (nobody can fight them: an attacker's row can be fought under 219, Friendly To All, too)
            {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true, untargetable: true}},
            if(way == [], do: {:cancel_timer, comer}, else: {:timer, comer, 1, {leaver, from, way}}),
            {:timer, tag, Holdout.scale(leaver.leave_ms), {leaver, at, leaver.path}}
            | stance(tag, leaver.emote)
          ],
          do: action

    for(body <- bodies, do: {:despawn, body.guid}) ++ come
  end

  # (an Emotes row that changes the stand state: the unit holds its animation where it stands, and puts its weapons away
  # when the row says so, `SheathWeapons`)
  defp stance(_tag, nil), do: []
  defp stance(tag, emote), do: [{:emote, {:spawned, tag}, emote, :silent}]

  # A walk drops that animation. VisualEffect 7019, on for the walk, bends the prisoner of "Gruesome Secrets" over it
  # (seen in the client). Their player alone sees them, and alone is sent it.
  defp gait(_ctx, _tag, nil, _walk_ms), do: []

  defp gait(ctx, {:leaver, _objective_id, _creature_id, player} = tag, visual_effect, walk_ms) do
    effects =
      for guid <- Context.spawned(ctx, tag),
          do: %{effect_id: :erlang.phash2({guid, visual_effect}), unit_id: guid, visual_effect_id: visual_effect}

    [
      {:packet, player, %ServerSpellVisualListAdd{effects: effects}},
      {:timer, {:gait_over, tag}, walk_ms, Enum.map(effects, & &1.effect_id)}
    ]
  end

  # Where the body lies, unless that is so far from the first point of the way that who gets up there would come late
  # for the rest of the scene.
  defp appears_at(%{path: [first | _]} = leaver, %{position: position}) do
    {to, _speed, _wait_ms} = leg(first, leaver)
    if Context.distance(position, to) <= leaver.body_within_m, do: position, else: leaver.at
  end

  defp appears_at(%{path: []}, %{position: position}), do: position
  defp appears_at(leaver, nil), do: leaver.at

  defp leg(%{to: to, speed: speed, wait_ms: wait_ms}, _leaver), do: {to, speed, wait_ms}
  defp leg(to, leaver), do: {to, leaver.speed, 0}


  # Who is there from the start on (the High Priest of "Treacherous Territory", the banner of "Yatish's Ultimatum"), one
  # for everybody: the row has no prerequisite, and a player who joins the run sees them too. One still there from the
  # last run goes first, with what they had left to say (each line has a timer of its own, by its place in the record: `lines/3`).
  defp appear(h) do
    for {leaver, tag} <- onlookers(h),
        unsaid = for({%{on: :won, creature_id: id}, i} <- Enum.with_index(h.lines), id == leaver.creature_id, do: i),
        action <-
          for(i <- unsaid, do: {:cancel_timer, {:line, h.objective_id, i}}) ++
            [
              {:cancel_timer, tag},
              {:despawn, {:spawned, tag}}
            ] ++ come_in(h, leaver, tag),
        do: action
  end

  # At once, or some time after the start.
  defp come_in(h, %{appear_ms: ms} = leaver, _tag) when ms > 0,
    do: [{:timer, {:enter, h.objective_id, leaver.creature_id}, Holdout.scale(ms), leaver}]

  defp come_in(_h, leaver, tag), do: enter(leaver, tag)

  # They come in: at their place, or at the first point of their way there.
  defp enter(leaver, tag) do
    [from | way] = leaver.come ++ [leaver.at]

    there =
      if way == [], do: there(leaver, tag), else: [{:timer, comer(tag), 1, {leaver, from, way}}]

    [
      {:spawn, leaver.creature_id, from,
       Map.merge(%{tag: tag}, facing(from, List.first(way) || leaver.look))},
      {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}}
      | there
    ]
  end

  defp comer({:leaver, objective_id, creature_id, player}),
    do: {:comer, objective_id, creature_id, player}

  # They come no nearer (or not at all, where they were still to come).
  defp leaves_off({:leaver, objective_id, creature_id, _player} = tag) do
    for timer <- [comer(tag), {:enter, objective_id, creature_id}],
        do: {:cancel_timer, timer}
  end

  # At their place, what they do there until they go.
  defp there(leaver, tag) do
    pose = if leaver.pose, do: [{:apply_aura, {:spawned, tag}, leaver.pose}], else: []
    pose ++ stance(tag, leaver.emote) ++ cast_at_start(leaver, tag)
  end

  # The spell held through the holdout (Kaiya's binding to a stone), at the unit it is for.
  defp cast_at_start(%{casts: %{start: {spell, creature_id}}}, tag),
    do: [{:cast, {:spawned, tag}, spell, {:creature_id, creature_id}}]

  defp cast_at_start(_leaver, _tag), do: []

  defp go_off(h), do: for({leaver, tag} <- onlookers(h), action <- go_off(leaver, tag, leaver.casts.won), do: action)

  defp go_off(leaver, tag, spell) do
    who = {:spawned, tag}
    last = if spell, do: [{:cast, who, spell, who}], else: []
    rise = if leaver.pose, do: [{:remove_aura, who, leaver.pose, :any}], else: []

    leaves_off(tag) ++
      end_held(leaver, tag) ++
      rise ++ last ++ die(leaver, tag) ++ [{:timer, tag, Holdout.scale(leaver.leave_ms), {leaver, leaver.at, leaver.path}}]
  end

  # (nobody can hurt it while the holdout runs, a script's kill included)
  defp die(%{dies: true}, tag), do: [{:set_flags, {:spawned, tag}, %{invulnerable: false}}, {:kill, {:spawned, tag}}]
  defp die(_leaver, _tag), do: []

  # A holdout that is lost: they go at once, or after the spell they have for it (not when the scripts are reloaded).
  defp gone(h, result), do: for({leaver, tag} <- onlookers(h), action <- gone(leaver, tag, result), do: action)

  defp gone(%{casts: %{lost: spell}} = leaver, tag, result) when spell != nil and result != :script_cancel,
    do: go_off(leaver, tag, spell)

  defp gone(leaver, tag, _result),
    do: leaves_off(tag) ++ end_held(leaver, tag) ++ [{:despawn, {:spawned, tag}}]

  defp end_held(%{casts: %{start: nil}}, _tag), do: []
  defp end_held(_leaver, tag), do: [{:stop_casting, {:spawned, tag}}]

  defp onlookers_come(%{shown_after_ms: 0} = h), do: appear(h)
  defp onlookers_come(h), do: [{:timer, {:onlookers, h.objective_id}, Holdout.scale(h.shown_after_ms), nil}]

  defp onlookers(%{leavers: leavers, objective_id: objective_id}),
    do: for(%{on: :start} = l <- leavers, do: {l, {:leaver, objective_id, l.creature_id, :everybody}})

  # Those that begin some time after the use, each with who opens it. With a cutscene (`scenes`): who gets it, whose is
  # not over yet, and whose screen is still black before it.
  defp open_all(ctx, s, opened) do
    Enum.reduce(opened, {[], s}, fn {%{objective_id: id} = h, guid}, {actions, s} ->
      audience = audience(ctx, h, guid)
      scene = %{opener: guid, opened: now(ctx), audience: audience, watching: audience, black: audience}
      scenes = if @cutscenes[id], do: Map.put(s.scenes, id, scene), else: s.scenes
      {actions ++ open(ctx, h, guid, audience), %{s | waiting: MapSet.put(s.waiting, id), scenes: scenes}}
    end)
  end

  # Who sees and hears what comes before it: who used the unit, and with a cutscene everybody near on the step.
  defp audience(ctx, h, guid) do
    others = if @cutscenes[h.objective_id], do: players(ctx, h, Holdout.join_range()), else: []
    [guid | List.delete(others, guid)]
  end

  # What comes before one that begins some time after the use, and its beginning.
  defp open(ctx, %{objective_id: id} = h, guid, audience) do
    before = if @cutscenes[id], do: Enum.flat_map(audience, &watch(ctx, h, &1)), else: lines(h, :used, audience)
    [begin_in(h, guid) | before] ++ fly_over(h) ++ event_on(h, audience)
  end

  defp begin_in(h, guid), do: {:timer, {:begin, h.objective_id}, Holdout.scale(h.start_after_ms), guid}

  # The way into a cutscene: the screen goes black, the interface with it, and the scene ends that black by itself. Each
  # player has the scene and its lines on timers of their own. The unit it starts with is in use until it goes from their
  # view: with its step done the client would light it up as one to use again.
  defp watch(ctx, %{objective_id: id} = h, guid) do
    said = for {:timer, {:line, ^id, i}, ms, line} <- lines(h, :used, [guid]), do: {:timer, {:line, id, {i, guid}}, ms, line}

    used =
      for %{guid: unit} <- Context.living(ctx, QuestHoldouts.starter(h)), do: {:packet, guid, %ServerUnitInUse{unit_id: unit, in_use: true}}

    [
      {:fade, guid},
      {:timer, {:black, id, guid}, Holdout.scale(@black_ms), nil},
      {:timer, {:scene, id, guid}, Holdout.scale(@scene_ms), nil} | used ++ said
    ]
  end

  # Who uses the unit when another one has just opened the wait gets the cutscene too, and the holdout begins that much
  # later: nobody is attacked while they watch.
  defp join(ctx, s, %{objective_id: id} = h, guid) do
    case s.scenes[id] do
      %{audience: audience, opened: opened} = scene ->
        if guid in audience or now(ctx) - opened > Holdout.scale(@late_ms) do
          {[], s}
        else
          scene = %{scene | audience: audience ++ [guid], watching: [guid | scene.watching], black: [guid | scene.black]}
          {[begin_in(h, scene.opener) | watch(ctx, h, guid)], put_in(s.scenes[id], scene)}
        end

      nil ->
        {[], s}
    end
  end

  # Who leaves the zone is not waited for, and would keep the black screen before the scene in the next one. Who has won
  # has the step done first.
  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    s = state(ctx)

    won = for {id, ^guid} <- s.won, do: id
    s = %{s | won: MapSet.reject(s.won, &match?({_id, ^guid}, &1))}
    done = for id <- won, action <- [{:cancel_timer, {:done, id, guid}} | done(ctx, id, guid)], do: action

    {actions, s} = Enum.flat_map_reduce(s.scenes, s, fn {id, scene}, s ->
      if guid in scene.audience, do: leave(QuestHoldouts.get(id), guid, scene, s), else: {[], s}
    end)

    {done ++ actions, s}
  end

  defp leave(%{objective_id: id} = h, guid, scene, s) do
    off = unsaid(h, guid) ++ [{:cancel_timer, {:black, id, guid}}, {:cancel_timer, {:scene, id, guid}} | if(guid in scene.black, do: [{:fade_end, guid}], else: [])]

    case Map.merge(scene, Map.new([:audience, :watching, :black], &{&1, List.delete(scene[&1], guid)})) do
      # (nobody is left: it waits for the next one who uses the unit, or comes back)
      %{audience: []} ->
        {off ++ [{:cancel_timer, {:begin, id}} | event_over(h, :reset)],
         %{s | waiting: MapSet.delete(s.waiting, id), scenes: Map.delete(s.scenes, id)}}

      scene ->
        {off ++ begin_when_over(h, scene), put_in(s.scenes[id], scene)}
    end
  end

  # A cutscene is over, by itself or skipped (an end that comes while the screen is black before it is another one's).
  # When it is for everybody who gets it, the holdout begins, if it was not time already.
  @impl true
  def on_cinematic_end(guid, module, ctx) do
    s = state(ctx)

    case Enum.find(s.scenes, fn {id, scene} -> @cutscenes[id] == module and guid in scene.watching and guid not in scene.black end) do
      {id, scene} ->
        h = QuestHoldouts.get(id)
        scene = %{scene | watching: List.delete(scene.watching, guid)}
        {unsaid(h, guid) ++ begin_when_over(h, scene), put_in(s.scenes[id], scene)}

      nil ->
        :ok
    end
  end

  # (a scene is forgotten as its holdout begins, so this one still waits)
  defp begin_when_over(h, %{watching: [], opener: opener}), do: [{:timer, {:begin, h.objective_id}, 1, opener}]
  defp begin_when_over(_h, _scene), do: []

  # What was still to be said to a player in their cutscene is not.
  defp unsaid(%{objective_id: id} = h, guid),
    do: for({%{on: :used}, i} <- Enum.with_index(h.lines), do: {:cancel_timer, {:line, id, {i, guid}}})

  # The units a run takes from its players' view (`hidden`), for its cutscene too.
  defp hide(_ctx, _h, [], _action), do: []

  defp hide(ctx, h, players, action) do
    units = for creature <- h.hidden, unit <- Context.living(ctx, creature), do: unit.guid
    for p <- players, do: {action, p, units}
  end

  defp done(ctx, objective_id, guid) do
    h = QuestHoldouts.get(objective_id)
    for(id <- h.also_does ++ [objective_id], do: {:advance_objective, guid, id, 1}) ++ hide(ctx, h, [guid], :show_to)
  end

  # The public event a record names, in the tracker of these players.
  defp event_on(%{public_event: nil}, _players), do: []
  defp event_on(%{public_event: id}, players), do: [{:public_event, :start, id}, {:public_event, :members, id, players}]

  defp event_over(%{public_event: nil}, _result), do: []
  defp event_over(%{public_event: id}, result), do: [{:public_event, :stop, id, result}]

  # Who has come or gone since: the event is in the tracker of who takes part (the dead too, and as far as the run keeps
  # them), and before it begins in that of the players on the step who are near.
  defp trackers(ctx, s) do
    for %{public_event: event, objective_id: id} = h when event != nil <- QuestHoldouts.in_world(ctx.world_id),
        runs? <- [Context.running?(ctx, {:quest_holdout, id})],
        runs? or id in s.waiting do
      {:public_event, :members, event, if(runs?, do: participants(ctx, id), else: players(ctx, h, Holdout.join_range()))}
    end
  end

  defp participants(ctx, id), do: for(%{guid: p} <- Context.players(ctx), PathHoldout.takes_part?(ctx, p, id), do: p)

  # Do players see something before it begins (the call and the ship of "Supply Drop")? Then one that starts again by itself has that too.
  defp opening?(%{start_after_ms: ms, flyover: flyover, lines: lines}),
    do: ms > 0 and (flyover != nil or Enum.any?(lines, &(&1.on == :used)))

  # What flies over from the use on (one still on its way from the use before goes first), along the curve of its spline.
  defp fly_over(%{flyover: nil}), do: []

  defp fly_over(%{flyover: %{creature_id: creature_id, spline: spline, speed: speed}, objective_id: objective_id}) do
    [from, to | _] = points = curve(spline, speed)
    tag = {:flyover, objective_id}

    [
      {:cancel_timer, tag},
      {:despawn, {:spawned, tag}},
      {:spawn, creature_id, from, Map.merge(%{tag: tag, keep_height: true, far_view: true}, facing(from, to))},
      {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}},
      # (once its viewers have it)
      {:timer, tag, 1, {tl(points), way_ms(points, speed), speed}}
    ]
  end

  # The points of a Spline2 row's way, `@curve_ms` apart at a speed.
  @curve_ms 250
  defp curve(spline_id, speed) do
    spline = spline(spline_id, speed)
    steps = ceil(spline.cycle_ms / @curve_ms)
    for i <- 0..steps, do: Spline.position_at(spline, i * spline.cycle_ms / steps)
  end

  defp spline(spline_id, speed) do
    {:ok, row} = Store.get_spline(spline_id)
    nodes = for n <- row.nodes, do: %{position: {n.position0, n.position1, n.position2}, delay: 0.0}
    {:ok, spline} = Spline.new(spline_id, nodes, row.spline_type || 1, 0, speed)
    spline
  end

  @doc "How long a unit takes along a Spline2 row at `speed` (m/s), in ms."
  @spec spline_ms(pos_integer(), number()) :: pos_integer()
  def spline_ms(spline_id, speed), do: max(ceil(spline(spline_id, speed).cycle_ms), 1)

  defp deliver(%{deliveries: nil}), do: []

  defp deliver(%{deliveries: d, objective_id: objective_id} = h),
    do: [{:timer, {:deliver, objective_id}, max(Holdout.scale(d.first_ms), 1), 0} | machine_comes(h, d.machine)]

  # The machine they come out of (one still leaving after the last run goes first).
  defp machine_comes(_h, nil), do: []

  defp machine_comes(%{objective_id: objective_id, position: place}, machine) do
    tag = {:machine, objective_id}

    [
      {:cancel_timer, tag},
      {:despawn, {:spawned, tag}},
      {:spawn, machine.creature_id, place,
       %{tag: tag, entity_type: @simple, display_info: machine.display_info, yaw: machine.yaw, keep_height: true}},
      {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}},
      # (once its viewers have it)
      {:timer, tag, 1, {:come, machine}}
    ]
  end

  # (its closing animation is part of the one it leaves with)
  defp machine_leaves(%{objective_id: objective_id, deliveries: %{machine: %{} = machine}}) do
    tag = {:machine, objective_id}

    [
      {:keep_stand_state, {:spawned, tag}, @closed},
      {:visual_effect, {:spawned, tag}, machine.leaves},
      {:timer, tag, Holdout.scale(machine.gone_ms), :gone}
    ]
  end

  defp machine_leaves(_h), do: []

  # What stands there only while it runs (one still there after the last run goes first).
  defp props_come(h) do
    for {tag, %{at: at, turn: {yaw, pitch, roll}}, props} <- props(h),
        action <-
          [
            {:cancel_timer, tag},
            {:despawn, {:spawned, tag}},
            {:spawn, props.creature_id, at,
             %{
               tag: tag,
               entity_type: @simple,
               yaw: yaw,
               pitch: pitch,
               roll: roll,
               keep_height: true,
               stand_state: props.stand
             }},
            {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}}
          ] ++ if(ms = props.opens_ms, do: [{:timer, tag, Holdout.scale(ms), {:open, props.open}}], else: []),
        do: action
  end

  # (its timer is the opening's too: a run that ends before it opens nothing)
  defp props_leave(h) do
    for {tag, _place, %{shuts_ms: shuts, gone_ms: gone, stand: stand}} <- props(h) do
      if shuts,
        do: {:timer, tag, Holdout.scale(shuts), {:shut, stand, Holdout.scale(gone - shuts)}},
        else: {:timer, tag, Holdout.scale(gone), :gone}
    end
  end

  defp props(%{props: nil}), do: []

  defp props(%{props: props, objective_id: objective_id}),
    do: for({place, i} <- Enum.with_index(props.places), do: {{:prop, objective_id, i}, place, props})

  # How long a way takes at a speed, in ms.
  defp way_ms(points, speed) do
    metres = points |> Enum.zip(tl(points)) |> Enum.map(fn {a, b} -> Context.distance(a, b) end) |> Enum.sum()
    max(round(1000 * metres / speed), 1)
  end

  defp cutscene(%{objective_id: objective_id}, players) do
    for module <- List.wrap(@cutscenes[objective_id]), player <- players, do: {:cinematic, player, module}
  end

  # The yaw that faces a point, as `CreatureCombat.script_face/4` turns a unit to it.
  defp facing({x, _, z}, {lx, _, lz}), do: %{yaw: :math.atan2(-(lx - x), -(lz - z))}
  defp facing(_at, nil), do: %{}

  @doc "How long the nearest unit of a creature needs to a point at a speed, in ms."
  @spec walk_ms(Context.t(), pos_integer(), {number(), number(), number()}, number()) :: pos_integer()
  def walk_ms(ctx, creature_id, to, speed) do
    distances = for unit <- Context.creatures(ctx, creature_id), do: Context.distance(unit.position, to)
    max(round(1000 * Enum.min(distances, fn -> 0 end) / speed), 1)
  end

  # A point 10 m in front of a place, as a yaw faces (`CreatureCombat.script_face/4` takes it back to the yaw).
  defp front({x, y, z}, {yaw, _pitch, _roll}), do: {x - 10 * :math.sin(yaw), y, z - 10 * :math.cos(yaw)}

  # Each line on a timer of its own (two of one text are both said); `to` are the players a Datachron call goes to.
  defp lines(h, on, to) do
    for {%{on: ^on} = line, i} <- Enum.with_index(h.lines),
        do: {:timer, {:line, h.objective_id, i}, Holdout.scale(line.at_ms), Map.put(line, :to, to)}
  end

  # One line at a time, at random, from each who mutters (`chatter`): `due` is when each speaks next, forgotten when
  # nobody is near. Looked at every `@check_ms`, so a line comes up to that much late.
  defp mutter(ctx, due) do
    speakers = for %{chatter: [_ | _]} = h <- QuestHoldouts.in_world(ctx.world_id), heard?(ctx, h), c <- h.chatter, do: c

    Enum.reduce(speakers, {[], %{}}, fn c, {said, next} ->
      {least, most} = c.every_ms

      case due[c.creature_id] do
        nil ->
          {said, Map.put(next, c.creature_id, now(ctx) + Holdout.scale(Enum.random(0..most)))}

        at ->
          if now(ctx) >= at do
            line = %{bubble: true, creature_id: c.creature_id, text_id: Enum.random(c.text_ids)}
            {[say(line) | said], Map.put(next, c.creature_id, now(ctx) + Holdout.scale(Enum.random(least..most)))}
          else
            {said, Map.put(next, c.creature_id, at)}
          end
      end
    end)
  end

  # Is somebody near whose step is not done, on the quest or not?
  defp heard?(ctx, h) do
    step = step(h)

    Enum.any?(Context.players_in_range(ctx, h.position, @return_range), &(not done?(ctx, &1.guid, h, step)))
  end

  defp rested?(nil, _now), do: true
  defp rested?(ended_at, now), do: now - ended_at >= Holdout.scale(@retry_ms)

  # Nothing when a run is going: that one can take the player in itself (`PathHoldout`). Who starts it takes part, though
  # their use of the unit may not be counted yet, with the others on the step.
  defp start(ctx, h, guid) do
    if Context.running?(ctx, {:quest_holdout, h.objective_id}), do: [], else: run(ctx, h, guid)
  end

  defp run(ctx, h, guid) do
    near = for p <- Context.players_in_range(ctx, h.position, Holdout.join_range()), do: p.guid

    if guid in near do
      others = for other <- near, other != guid, on_step?(ctx, other, h), do: other
      # (who follows its players goes, and the run has its own come from there, for everybody to see)
      players = [guid | others]
      followers = for p <- players, unit <- followers(ctx, h, p), do: unit

      args = %{
        plan: h,
        participants: players,
        position: h.position,
        beacon: nil,
        defenders: for(unit <- followers, %{alive?: true, position: at} <- [Context.creature(ctx, unit)], do: at)
      }

      # (who is there from the start before the cutscene that shows them)
      for(unit <- followers, do: {:despawn, unit}) ++
        [
          {:start_script, {:quest_holdout, h.objective_id}, PathHoldout, args}
          | onlookers_come(h) ++ deliver(h) ++ props_come(h) ++ event_on(h, players) ++ if(h.start_after_ms > 0, do: [], else: cutscene(h, players))
        ]
    else
      []
    end
  end

  # Did the player do what starts the holdout? Taking the quest, or using the unit, which a step of its own names
  # ("(Optional) Arm Chernobog's Last Charge" in "Ravenous Dusk"). With no such step the unit is used again; so too
  # while that step is a script's own and open, as the use does not do it ("Striking Morale"; `/c quest step` can).
  defp begun?(_ctx, _guid, %{start: :accept}), do: true

  defp begun?(ctx, guid, h) do
    step = unit_step(h) || scripted_step(h)
    step != nil and done?(ctx, guid, h, step)
  end

  # Is it the unit's turn: its own step ("Use the Exo-Lab Door Control Console 2") the one to do now, or the holdout's
  # once that step is done (a run that was lost)? A unit whose step is not open yet starts nothing, though the holdout's
  # own step is open from the accept ("Rowsdower at Stake": no Rowsdowers to secure at the post yet).
  defp in_turn?(ctx, guid, h) do
    case unit_step(h) do
      nil -> active?(ctx, guid, h, step(h))
      own -> active?(ctx, guid, h, own) or (done?(ctx, guid, h, own) and active?(ctx, guid, h, step(h)))
    end
  end

  # (a player who has only just come in may have no log yet)
  defp active?(ctx, guid, h, step) do
    log = Context.quest_log(ctx, guid)
    step != nil and log != nil and QuestLog.objective_active?(log, h.quest_id, step)
  end

  defp done?(ctx, guid, h, step) do
    log = Context.quest_log(ctx, guid)
    log != nil and QuestLog.objective_complete?(log, h.quest_id, step)
  end

  # (one whose client can still be on the loading screen does not start it yet: `BezgelorWorld.Zone.Arrival`)
  defp past_loading?(ctx, guid), do: match?(%{arriving?: false}, Context.player(ctx, guid))

  @doc """
  The index of the step that starts it: the one its record names, or the one that counts the unit it starts with, if one
  does.
  """
  @spec unit_step(QuestHoldouts.t()) :: non_neg_integer() | nil
  def unit_step(%{start: {:step, objective_id}, quest_id: quest_id}) do
    with {:ok, info} <- Info.get(quest_id), do: Enum.find_index(info.objectives, &(&1.id == objective_id))
  end

  def unit_step(%{start: {how, creature_id}, quest_id: quest_id}) do
    event = if how == :talk, do: :interact, else: :activate

    with {:ok, info} <- Info.get(quest_id) do
      # (a step with a place of its own is done by another unit of the creature: the first journals of "A Rose Forgotten")
      Enum.find_index(
        info.objectives,
        &(StepPlaces.place(&1.id) == nil and ObjectiveRules.matches?(&1, {event, creature_id}, MapSet.new()))
      )
    else
      _ -> nil
    end
  end

  # The index of the step that names the unit it starts with and that a script does itself, so that no use counts for it.
  defp scripted_step(%{start: {_how, creature_id}, quest_id: quest_id}) do
    with {:ok, info} <- Info.get(quest_id) do
      Enum.find_index(info.objectives, &(&1.data == creature_id and Registry.owned_objective?(&1.id)))
    else
      _ -> nil
    end
  end

  # The step's index in its quest.
  defp step(h) do
    with {:ok, info} <- Info.get(h.quest_id),
         do: Enum.find_index(info.objectives, &(&1.id == h.objective_id))
  end
end
