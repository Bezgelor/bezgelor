defmodule BezgelorWorld.Scripts.ProtogamesAcademy do
  @moduledoc """
  Protogames Academy (world 3173, a level 10 dungeon, veteran 50): what the bosses' encounter scripts
  (`protogames-academy.json`, `Script.Encounter`, `Scripts.ProtogamesAcademy.*`) do not do by
  themselves. Runs once per instance. Research and the label of every value:
  `docs/research/2026-10-12-protogames-academy.md`, `docs/dungeons/protogames-academy.md`.

    * starts public event 667 (medals by points). The group arrives in the saucer of zone 4509 with a
      **Start Button** (Creature2 68339, objective 4341) in front of it; activating it completes the
      initiation (the signal `"start"` does too: GM, tests). Phineas A. Rotostar and two
      Cambots appear behind it, he welcomes the trainees and the Cambots take their pictures (`routes.intro`
      of the data); then they are gone, the group is carried to the first room, the clock of the timer bonus
      starts and the gather objective (4490) opens (before that the players dissolve: a teleport-out visual). Nothing stands in the
      rooms before;
    * the **ready circles**: before every boss a gather objective opens ("Gather to begin the next assessment", the
      event's ParticipantsInTriggerVolume objectives: `@gathers`) and a blue ring (Creature2 70003 "[UPJ] Gather
      Objective Location") lies on the ground where its volume is. The boss appears only when every player in the
      instance stands in it (the event counts them once a second, within the 8.5 m of the ring: `radii` of the event's
      definition), half a second after that, so about a second after the last one stepped in; the ring goes then.
      `/c script signal ring <Creature2 id>[:<display id>[:<metres into the floor>[:<count>:<spacing>]]]` shows another unit in its place, for a tester comparing them on the client;
    * the **gauntlet**: seven bosses, one at a time. The rooms overlap and bosses 4-6 share an arena, so
      each boss is spawned (`Scripts.Expedition.phase_actions/3`, the spawns' `phase`: boss n is phase n)
      after the one before it is down. Inside the first room (to Gromka, and back for
      Iruki) a **Launcher** (Creature2 67539, `...Launcher`) appears in the middle of the room the moment its
      boss falls and stays until everybody has stepped into it and been thrown over to the next assessment;
      the ready circle opens at the last landing. To the Seminar and the Review Zone, which are kilometres
      away, a **teleporter** appears where the boss's ready circle was the moment he falls (after Iruki and after
      Super-Invulnotron: `routes.transfers.teleporter`), and its turnstile objective opens ("Go to the next event!":
      4501, 4500). Whoever walks into it, or uses it, is carried to the next area with the client's loading screen;
      it stays until nobody, dead or alive, is left on its side, then it goes, the objective is done and the ready
      circle opens 6 s later. The group's place (where a late arrival is carried) is the next area from the first
      player who goes. Without a teleporter in the data the group is carried 20 s after the boss falls. Bosses 5
      and 6 stay in the Seminar: their circle opens after 20 s;
    * the **challenges** (the event holds them unless a script fails them): a death fails Immortal (4436) and
      Deathless in the Dungeon (5156); a Shield and Destroy that completes fails Can't Hold Us Back (4437);
      Gromka's Flamethrower or Flame Wave hitting a player fails Dodge This (4438); Meteor Fire, Stay Off
      Target (4439); Magma Rock or Magma Shard, Shard Shirker (4487); a Bomb-O-Tron exploding, Defuse the
      Situation (4517); the Frost Machine, Just Right (4518); a Botherbot, Botherbot Bustle (4519); more than
      six Melee Mechs at once, Scrapyard Cleanup (4934). Veteran: five Botherbots destroyed (4935) and fifteen
      Flamelings within ten seconds (4936) are counted, and a Bomb-O-Tron that stands for 18 s fails Bomb-O-Tron
      Blitz (4933, `...BombOTron`); the three whose mechanics are not built (4930-4932) are
      failed at the start, and on normal all seven veteran-only challenges are, so that no medal points are
      given for them;
    * **Wrathbone's death** completes his objective, earns the timer bonus 4960 within 23 minutes and completes
      the event; the exit portal (Creature2 69790) appears near where the last ready circle was (nothing stands
      there before), and the gate of his arena opens, so a player left outside it can reach the portal (#2281); `instance.completed` is emitted per player when the event ends (medal by points: event 667).
  """
  use BezgelorWorld.Script, map: 3173

  require Logger

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.{Context, Encounter, Scene, ScenePlayer}
  alias BezgelorWorld.Scripts.Expedition
  alias BezgelorWorld.Scripts.ProtogamesAcademy.Launcher

  @world 3173
  @event 667
  @initiation 4341
  @start_button 68_339
  @exit_console 67_330
  @tutor_ids [69_838, 69_839, 69_840, 69_841, 69_842, 69_844]
  @wrathbone_ids [67_944, 71_226]
  # (a circle opened again after a wipe counts the players itself, within the ring's 8.5 m)
  @regather_m 8.5
  @scene_names ~w(intro phineas1 crossing crossing_back phineas2 phineas3 wrathbone)
  # A late arrival further than this from the group's room is carried there, this long after it entered.
  @catch_up_m 300.0
  @catch_up_ms 2_000
  @timer_bonus 4960
  @bonus_minutes 23

  # The bosses in order, with their objectives.
  @order [
    {"invulnotron", 4342},
    {"gromka", 4496},
    {"iruki", 4495},
    {"seek_n_slaughter", 4497},
    {"icebox", 4498},
    {"super_invulnotron", 4499},
    {"wrathbone", 4346}
  ]

  # The bosses that, the first time they appear, wait for Phineas's line as their assessment opens before they attack
  # (their script's signal `opening`; Gromka: a tester on the client, 2026-12-07).
  @openings ["gromka"]

  # The bosses that appear out of combat and wait for an ordinary pull: someone comes within their aggro range or strikes
  # them. Neither the ready circle nor Phineas's line starts the fight, and after a wipe they appear out of combat again
  # (Iruki: a tester's review of reference videos, 2026-12-08, unlike the first two bosses; Seek-N-Slaughter: the
  # same, 2026-12-09; Icebox Mk. 2: the tester, 2026-12-09; Super-Invulnotron: a tester, 2026-12-10).
  @pulled ["iruki", "seek_n_slaughter", "icebox", "super_invulnotron"]

  # The gather before boss n (index in @order): its objective and the place (`routes.transfers.positions`) of its
  # volume, the objective's WorldLocation2 (derived; counted within the ring, 8.5 m: the definition's `radii`). The first room's two, Gromka's and the
  # Review Zone's are the only ones at their places; which of the Seminar's three (4343, 4491, 4494) opens before
  # which of its bosses is a guess.
  @gathers [{4490, "iruki"}, {4493, "gromka"}, {4492, "iruki"}, {4491, "seminar"}, {4494, "seminar"}, {4343, "seminar"}, {4345, "review"}]
  # The ring on the ground of a gather volume: Creature2 70003 "[UPJ] Gather Objective Location [DNT]", a Simple unit
  # (entity type 10) with the display of the client's other gather rings (30327) and faction 219 (derived).
  @ring 70_003
  @ring_display 30_327
  @ring_faction 219
  # The ring stands this far above the gather point: its model reaches about as far below its origin as above it (the
  # mesh of PRP_Quest_SymbolicItems_AOIRing_000 runs from -4.96 to 5.65 at scale 1, and the unit's scale is 0.5), so at
  # the floor half of it is under the floor (a tester on the client: lifted, the whole ring shows, as in a recording).
  @ring_lift 2.8
  # The boss appears this long after the event has counted everybody inside (it counts once a second: guess).
  @ready_ms 500

  # Where the group is put before boss n (index in @order), if anywhere.
  @transfers %{1 => "gromka", 2 => "iruki", 3 => "seminar", 6 => "review"}

  @immortal 4436
  @deathless 5156
  @cant_hold 4437
  @dodge 4438
  @meteor 4439
  @shard 4487
  @defuse 4517
  @just_right 4518
  @bustle 4519
  @blitz 4933
  @cleanup 4934
  @bother_bots 4935
  @flameling_finisher 4936
  @vet_only [4930, 4931, 4932, 4933, 4934, 4935, 4936]
  @unbuilt [4930, 4931, 4932]
  @challenges [@immortal, @deathless, @cant_hold, @dodge, @meteor, @shard, @defuse, @just_right, @bustle]

  # spell -> the challenge a hit on a player loses (the spells of the texts of the challenges, and the field they leave)
  @hits %{
    76_209 => @dodge,
    76_221 => @dodge,
    # (Meteor Fire hurts only with 76532, the landed meteor's ground: the circle, 76269, takes the player it followed
    # as it stops, with no damage, and the field 76278 carries 76532)
    76_532 => @meteor,
    # (Magma Rock hurts with 77003, its landing: the circle, 76999, follows its player and is cut off before it
    # completes, with no damage)
    77_003 => @shard,
    77_006 => @shard,
    76_342 => @defuse,
    76_576 => @just_right,
    77_408 => @just_right,
    77_081 => @bustle,
    81_965 => @bustle
  }

  # A veteran Bomb-O-Tron's Explosion, cast by an invisible unit where the bomb stood; the unit goes `@blast_ms` later.
  @bomb_blast 81_665
  @blast_unit 56_572
  @blast_ms 3_000
  @mechs [68_242, 71_208]
  @mech_limit 6
  @botherbots [68_101, 71_213]
  @bot_goal 5
  @flamelings [67_977, 71_229]
  @flameling_goal 15
  @flameling_window_ms 10_000

  # A tester who starts at a boss (`boss_start/1`, the signal `"goto"`) stands this far short of its ready circle (outside
  # the ring's 8.5 m) where the group's own arrival is further from it than `@approach_far_m` (ours: a testing aid).
  @approach_m 12.0
  @approach_far_m 25.0

  @loot_ms 20_000
  @arrive_ms 6_000

  # The turnstile objective ("Go to the next event!") of the teleporter to a place (derived: each stands at the
  # WorldLocation2 of the gather volume the group leaves, 4501 at WL48842 and 4500 at WL48846).
  @turnstiles %{"seminar" => 4501, "review" => 4500}
  # How often the teleporter looks who stands in it (guess: often, so the dissolve starts as the player steps on).
  @teleporter_ms 100
  # (Faction2 166, the Dominion)
  @dominion 166
  # A player who takes a teleporter leaves as the group leaves the saucer (the welcome scene's last events, `routes.intro`
  # of the data: the dissolve, the fade to black, the carry); these when the scene's data has none.
  @leave_visual 31_382
  # The teleporter's dissolve: VisualEffect 47506, the row that is the scene's 31382 (the same model, attachment, scale,
  # flags and 2 s) without its 1.5 s startDelay, so it begins as the player steps on (derived: the VisualEffect table).
  @teleport_visual 47_506
  @leave_fade_ms 1_910
  @leave_go_ms 1_450
  @leave_start_delay_ms 1_500

  @doc "The public event."
  def public_event, do: @event

  # routes.holocrypts.stations: tester placements of 36495, in the order of nearby
  # WorldLocation2 49038-49041. Footage r2ds448xDzY (66:57, 68:26) supports waking
  # on Gromka's side only. Using the group's place for all of event 667 is our rule:
  # the welcome carry (4490), group_over (4493, then back to Basic for 4492),
  # and the first carry through 4501 (Seminar) or 4500 (Review, inside gate 68396).
  # A wipe reopens the circle without changing place.
  @stations %{"start" => 0, "gromka" => 1, "iruki" => 0, "seminar" => 2, "review" => 3}

  @doc "The group's Holo-Crypt on either difficulty, or nil while still in the saucer."
  @spec checkpoint(map()) :: {:ok, map(), String.t()} | nil
  def checkpoint(%{place: place}) when is_map_key(@stations, place) do
    doc = Instances.for_world(@world)
    stations = get_in(doc, ["routes", "holocrypts", "stations"]) || []

    case Enum.at(stations, @stations[place]) do
      %{"position" => [x, y, z]} ->
        ctx = %{world_id: @world, instance: doc, position: {x, y, z}}
        BezgelorWorld.HoloCrypt.instance(ctx, fn _ -> false end)

      _ ->
        nil
    end
  end

  def checkpoint(_run), do: nil

  @doc "The bosses in order: `{encounter id, objective}`."
  def order, do: @order

  @doc "The gathers in the order of their bosses: `{objective, place}`."
  def gathers, do: @gathers

  @doc "The ring of a gather volume (Creature2)."
  def ring, do: @ring

  @doc """
  Where a tester who starts at boss `n` (1 to 7, the place in `order/0`) is put: `{position, yaw}`, a little short of
  that boss's ready circle and facing it, or nil (`BezgelorWorld.Instances.BossStart`: the script moves its own run
  there, the signal `"goto"`). It is where the group comes to the circle in a run (where the welcome
  sets it down, where the Launcher's throw lands, where the teleporter arrives); where that is far from the circle
  (the Review Zone's arrival, 137 m), the point `@approach_m` short of the circle on the way from it.
  """
  @spec boss_start(term()) :: {{float(), float(), float()}, float()} | nil
  def boss_start(n) when is_integer(n) and n >= 1 and n <= length(@order) do
    index = n - 1
    {_, place} = Enum.at(@gathers, index)
    {cx, cy, cz} = circle = position(place)

    {fx, fy, fz} =
      from =
      case {index, landing(place)} do
        {0, _} -> position("start")
        {_, {_, _, _} = land} -> land
        _ -> arrival(place)
      end

    distance = Context.distance(from, circle)

    at =
      if distance <= @approach_far_m do
        from
      else
        t = @approach_m / distance
        # (the floor between the two is not known: a metre above the straight line, so that the tester comes down on it)
        {cx + (fx - cx) * t, cy + (fy - cy) * t + 1.0, cz + (fz - cz) * t}
      end

    {at, Keyword.get(toward(at, circle), :yaw, 0.0)}
  end

  def boss_start(_n), do: nil

  # Where the Launcher's throw to `place` comes down (`routes.transfers.launcher.land`), or nil.
  defp landing(place) do
    case get_in(Instances.for_world(@world) || %{}, ["routes", "transfers", "launcher", "land", place]) do
      [x, y, z] -> {x / 1, y / 1, z / 1}
      _ -> nil
    end
  end

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    difficulty = (instance && instance[:difficulty]) || 0
    veteran? = difficulty == 1

    # (a challenge that cannot be earned here is failed at once, so the event does not hold it to the end)
    never = if veteran?, do: @unbuilt, else: @vet_only

    state = %{
      difficulty: difficulty,
      started: false,
      departed: false,
      # (where the group is: a place of `routes.transfers.positions`, nil while it is in the saucer)
      place: nil,
      # (the boss, an index in @order, whose ready circle is open)
      gather: nil,
      # (the welcome scene's play state: `ScenePlayer`)
      scene: ScenePlayer.new(),
      started_at: now(ctx),
      lost: MapSet.new(never),
      deaths: 0,
      complete: false,
      killed: [],
      bots: 0,
      flamelings: []
    }

    Logger.info("[Dungeon] Protogames Academy started (difficulty #{difficulty}, #{inspect(instance && instance.owner)})", zone_id: @world)

    {[{:public_event, :start, @event}] ++ for(id <- never, do: {:public_event, :fail, @event, id}) ++ holocrypts() ++ gate(), state}
  end

  # -- the Start Button -------------------------------------------------------------------------

  @impl true
  def on_activate(player, %{creature_id: @start_button}, kind, ctx) when kind in [:activate, :plain, :interact] do
    Logger.info("[Dungeon] Protogames Academy: #{player.name} pressed the Start Button", zone_id: @world)
    begin(state(ctx), ctx)
  end

  # The exit console in the saucer: out of the instance.
  def on_activate(player, %{creature_id: @exit_console}, kind, ctx) when kind in [:activate, :plain, :interact],
    do: {[{:leave_instance, player.guid}], state(ctx)}

  # A role hologram of the Seminar says its text (`routes.tutors`, `text_ids`: the first is the Exiles' copy).
  def on_activate(_player, %{creature_id: id, guid: guid}, kind, ctx) when id in @tutor_ids and kind in [:activate, :plain, :interact] do
    case Enum.find(tutor_stations(), &(id in [&1["exile"], &1["dominion"]])) do
      %{"text_ids" => [exile, dominion]} = s -> {[{:say, guid, {:text_id, if(id == s["dominion"], do: dominion, else: exile)}}], state(ctx)}
      _ -> :ok
    end
  end

  # A teleporter that is used (the client may offer it as a unit to interact with): as walking into it.
  def on_activate(player, %{creature_id: id}, kind, ctx) when kind in [:activate, :plain, :interact] do
    state = state(ctx)

    with %{place: place} = t <- Map.get(state, :teleport),
         {^id, _, _, _} <- teleporter_to(place),
         %{alive?: true} <- Context.player(ctx, player.guid),
         false <- Map.has_key?(leaving(state), player.guid) do
      {actions, state} = leave([player.guid], place, state)
      {actions, Map.put(state, :teleport, %{t | gone: true})}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The initiation is done: the button goes and the welcome scene plays (`routes.intro`, `ScenePlayer`: Phineas and his
  # Cambots appear, he welcomes the group while they take their pictures); when it ends the group is carried to the
  # first room (`on_timer({:scene, :end})`). Once.
  defp begin(%{started: false, complete: false} = state, ctx) do
    {stop, state} = select(state, "intro")
    play = play(state)
    {actions, play} = ScenePlayer.start(play, ScenePlayer.scene(play, intro()), now(ctx))
    {[{:public_event, :advance, @event, @initiation, 1}, {:despawn, {:creature_id, @start_button}}] ++ stop ++ actions, Map.put(%{state | started: true}, :scene, play)}
  end

  defp begin(state, _ctx), do: {[], state}

  defp intro, do: get_in(Instances.for_world(@world) || %{}, ["routes", "intro"]) || %{}

  # (an instance that began before the scene's play state existed, after a reload of the scripts, is given one)
  defp play(%{scene: %{staged: _} = play}), do: play
  defp play(_state), do: ScenePlayer.new()

  # -- the scenes ------------------------------------------------------------------------------------
  #
  # The script has several scenes (`@scene_names`): the welcome (`routes.intro` of the data) and those of
  # `routes.scenes`: Phineas at the first ready circle of each of the three areas, his crossing of the first room
  # when its first boss falls and back when its second does (`crossing`, `crossing_back`), and where Wrathbone gets up. One is
  # the scene at hand (`state.scene_name`, with its play state `state.scene`): the one that plays, and the one `/c scene`
  # is for (`/c scene use <name>`). A tester's changes to the others are kept in `state.tuned`.

  defp scene_data("intro"), do: intro()
  # (each offers the tuner the welcome's effects)
  defp scene_data(name) do
    case get_in(Instances.for_world(@world) || %{}, ["routes", "scenes", name]) do
      %{} = scene -> Map.put_new(scene, "effect_choices", intro()["effect_choices"] || [])
      _ -> %{}
    end
  end

  defp scene_name(state), do: Map.get(state, :scene_name) || "intro"

  # A scene as a tester has changed it, else as the data has it.
  defp scene_of(state, name) do
    if name == scene_name(state),
      do: ScenePlayer.scene(play(state), scene_data(name)),
      else: Map.get(Map.get(state, :tuned) || %{}, name) || scene_data(name)
  end

  # Another scene is the one at hand: the one before stops (its units go).
  defp select(state, name) do
    current = scene_name(state)

    if current == name do
      {[], state}
    else
      {actions, play} = ScenePlayer.stop(play(state), scene_of(state, current))
      tuned = Map.put(Map.get(state, :tuned) || %{}, current, play.tuned)
      {actions, state |> Map.put(:tuned, tuned) |> Map.put(:scene_name, name) |> Map.put(:scene, %{ScenePlayer.new() | tuned: tuned[name]})}
    end
  end

  # The scene Phineas plays when the ready circle of boss `index` fills (`circle` of a scene of `routes.scenes`), once.
  defp greeting(index, state) do
    Enum.find(@scene_names -- ["intro"], fn name -> scene_data(name)["circle"] == index and name not in Map.get(state, :greeted, []) end)
  end

  # The group is in `place` for the first time: Phineas is there already when his scene of its first circle says so
  # (`hold`), at the scene's start.
  defp await(place, state, ctx) do
    index = Enum.find_index(@gathers, fn {_, p} -> p == place end)
    name = greeting(index, state)

    if name != nil and scene_data(name)["hold"] == true and Map.get(state, :place) != place and not ScenePlayer.real?(play(state)) do
      {stop, state} = select(state, name)
      {actions, play} = ScenePlayer.hold(play(state), scene_of(state, name), now(ctx))
      {stop ++ actions, Map.put(state, :scene, play)}
    else
      {[], state}
    end
  end

  # A tester starts at boss `index` (`goto`): no scene plays, but Phineas is where the last of his scenes before that
  # boss's fight would have left him (a scene of a ready circle `circle` comes at that boss, one `after_boss` as that
  # boss falls), and he stays there, as after a real run. Without it he was nowhere, and his lines in the Seminar's
  # fights (Icebox Mk. 2's, Super-Invulnotron's), said by his unit, were never heard (a tester, 2026-12-09).
  defp rest(index, state, ctx) do
    when_ = fn name ->
      data = scene_data(name)

      cond do
        is_integer(data["circle"]) -> data["circle"]
        is_integer(data["after_boss"]) -> data["after_boss"] + 0.5
        true -> nil
      end
    end

    last =
      (@scene_names -- ["intro"])
      |> Enum.map(&{&1, when_.(&1)})
      |> Enum.filter(fn {_, at} -> at != nil and at <= index end)
      |> Enum.max_by(&elem(&1, 1), fn -> nil end)

    case last do
      {name, _} ->
        {stop, state} = select(state, name)
        {actions, play} = ScenePlayer.rest(play(state), scene_of(state, name), now(ctx))
        {stop ++ actions, Map.put(state, :scene, play)}

      nil ->
        {[], state}
    end
  end

  # Boss `index` has fallen: Phineas goes on ahead of the group, by the scene whose `after_boss` is that boss (once; he
  # leaves from where the scene before left him, so its units are made without their appearing).
  defp follow(index, state, ctx) do
    name = Enum.find(@scene_names -- ["intro"], &(scene_data(&1)["after_boss"] == index and &1 not in Map.get(state, :greeted, [])))

    if name != nil and not ScenePlayer.real?(play(state)) do
      # (the units the scene before left standing are the same creatures: this scene takes them over as they are, so
      # nobody goes and comes back; any other units go, and this scene makes its own)
      before = scene_of(state, scene_name(state))
      same? = play(state).staged and cast(before) == cast(scene_of(state, name))
      {stop, state} = select(state, name)
      stop = if same?, do: Enum.reject(stop, &match?({:despawn, {:spawned, {:scene_unit, _}}}, &1)), else: stop
      {actions, play} = ScenePlayer.start(%{play(state) | staged: same?}, scene_of(state, name), now(ctx), keep: same?)
      {stop ++ actions, state |> Map.put(:scene, play) |> Map.put(:greeted, [name | Map.get(state, :greeted, [])])}
    else
      {[], state}
    end
  end

  # The creatures of a scene's units, in order.
  defp cast(scene), do: for(unit <- Scene.units(scene), do: unit["creature_id"])

  # Where Wrathbone appears and which way he faces (the first key of the scene `wrathbone`): `{position, yaw}` or nil.
  defp rise(state) do
    with %{"units" => [%{} = unit | _]} <- scene_of(state, "wrathbone"),
         {{x, _, z} = at, {lx, _, lz}} <- Scene.pose(unit, 0) do
      {at, :math.atan2(-(lx - x), -(lz - z))}
    else
      _ -> nil
    end
  end

  # -- the ready circles ---------------------------------------------------------------------------

  # The ready circle of boss n opens: its gather objective, and the ring where its volume is.
  defp open_gather(index, state) do
    {objective, place} = Enum.at(@gathers, index)
    Logger.info("[Dungeon] Protogames Academy: the ready circle of #{elem(Enum.at(@order, index), 0)} opens", zone_id: @world)
    {[{:public_event, :activate, @event, objective}] ++ ring(state, place), Map.put(state, :gather, index)}
  end

  # The ring's units (a tester's other unit, `/c script signal ring`, keeps its own display unless the tester names one,
  # stands `drop` metres into the floor, and is there `count` times, each `spacing` metres above the last).
  defp ring(state, place) do
    {id, display, drop, count, spacing} = Map.get(state, :ring) || {@ring, @ring_display, -@ring_lift, 1, 0}
    {x, y, z} = position(place)
    display = if display, do: [display_info: display], else: []
    for n <- 0..(count - 1), do: {:spawn, id, {x, y - drop + n * spacing, z}, [tag: :ready_circle, entity_type: 10, faction: @ring_faction] ++ display}
  end

  # Everybody in the instance stands in the open circle (the event's count, once a second): the ring goes and the boss
  # appears a moment later. A gather objective that succeeds any other way (a GM's kill completes the steps before it)
  # brings nobody.
  @impl true
  def on_public_event_objective(@event, objective, :succeeded, _count, ctx) do
    state = state(ctx)
    index = Enum.find_index(@gathers, fn {id, _} -> id == objective end)

    # (the last assessment: the gate of the arena shuts behind the group)
    shut = if index == length(@order) - 1, do: gate(:close), else: []

    if index != nil and Map.get(state, :gather) == index and not state.complete do
      state = Map.put(state, :gather, nil)
      gone = [{:despawn, {:spawned, :ready_circle}}] ++ shut

      case greeting(index, state) do
        # (the first circle of an area: Phineas does his scene, and the boss appears when it ends, `scene_timer/2`)
        name when is_binary(name) ->
          {stop, state} = select(state, name)
          scene = scene_of(state, name)
          {actions, play} = ScenePlayer.start(play(state), scene, now(ctx), keep: scene["hold"] == true)
          {gone ++ stop ++ actions, state |> Map.put(:scene, play) |> Map.put(:greeted, [name | Map.get(state, :greeted, [])])}

        nil ->
          # (a tester's Wrathbone, of the scene `wrathbone`, makes way for the boss)
          {stop, play} = if scene_name(state) == "wrathbone", do: ScenePlayer.stop(play(state), scene_of(state, "wrathbone")), else: {[], play(state)}
          {gone ++ stop ++ [{:timer, {:appear, index}, @ready_ms}], Map.put(state, :scene, play)}
      end
    else
      :ok
    end
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # -- signals ---------------------------------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, state(ctx), ctx)

  # A line in the chat of the GM who sent a signal (nothing when a signal names none).
  defp told(data, text) do
    case is_map(data) && (data[:gm] || data["gm"]) do
      guid when is_integer(guid) -> [{:packet, guid, BezgelorProtocol.Packets.World.Chat.ServerChat.system(text)}]
      _ -> []
    end
  end

  defp boss(%{"boss" => boss}), do: boss
  defp boss(%{boss: boss}), do: to_string(boss)
  defp boss(_), do: nil

  defp signal("boss_down", data, state, ctx) do
    id = boss(data)

    case Enum.find_index(@order, fn {boss_id, _} -> boss_id == id end) do
      nil ->
        {[], state}

      # (the end comes once: a second report of his fall brings no second exit portal)
      index when index == length(@order) - 1 ->
        if state.complete, do: {[], state}, else: finish(%{state | killed: [id | state.killed]}, ctx)

      index ->
        {_, objective} = Enum.at(@order, index)
        Logger.info("[Dungeon] Protogames Academy: #{id} is down", zone_id: @world)
        # (a boss that fell without the steps before him, a GM's kill: they are done with him, so the sequence goes on,
        # and a ready circle that was open for him is closed)
        {gather, _} = Enum.at(@gathers, index)
        opening = if(index == 0, do: ensure(ctx, @initiation), else: []) ++ ensure(ctx, gather)
        open? = Map.get(state, :gather) == index
        close = if open?, do: [{:despawn, {:spawned, :ready_circle}}], else: []
        state = if open?, do: Map.put(state, :gather, nil), else: state
        # (and a teleporter that still led to him, or to a boss before him, is done with)
        {passed, state} = pass_teleporter(index, state, ctx)
        {next, state} = onward(index + 1, state, ctx)
        {follow, state} = follow(index, state, ctx)
        {opening ++ close ++ passed ++ follow ++ [{:cancel_timer, {:appear, index}}] ++ ensure(ctx, objective) ++ next, Map.put(%{state | killed: [id | state.killed]}, :fighting, nil)}
    end
  end

  # The Launcher has thrown everybody over (`...Launcher`): the ready circle of that assessment opens at the
  # last landing.
  defp signal("group_over", data, state, _ctx) do
    place = data["place"] || data[:place]

    case Enum.find(@transfers, fn {_index, p} -> p == place end) do
      {index, _} when not state.complete ->
        {[{:timer, {:gather, index}, Launcher.launch_ms()}], Map.put(state, :place, place)}

      _ -> {[], state}
    end
  end

  # A veteran Bomb-O-Tron (`...BombOTron`) is destroyed: it goes off where it stood, with its own stats, before it is
  # gone. Its circle is not drawn, as the normal bomb's is not.
  defp signal("bomb_destroyed", %{guid: guid, position: position, level: level}, state, _ctx) do
    tag = {:bomb_blast, guid}

    {[
       {:spawn, @blast_unit, position, [tag: tag, level: level, faction: 233, stats_of: guid]},
       {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
       {:auto_attack, {:spawned, tag}, false},
       {:cast, {:spawned, tag}, @bomb_blast, {:spawned, tag}, draw_telegraphs: false},
       {:timer, {:blast_over, tag}, @blast_ms}
     ], state}
  end

  defp signal("bomb_too_old", _data, state, ctx),
    do: fail(state, @blitz, "a Bomb-O-Tron stood for 18 s", ctx)

  defp signal("start", _data, state, ctx), do: begin(state, ctx)

  # `/c script signal goto <n>` (and `/c instance boss <n>`, which sends it to a new instance): a tester starts at
  # boss `n` (1 to 7). In an instance nobody has started, the run is as if the bosses before it had fallen: the
  # initiation, their objectives and the teleporters on the way are done, the group's place is that boss's area, the
  # clock starts, and its ready circle is open; whoever is inside is carried to just short of it (`boss_start/1`). The
  # ready circles of the bosses before it never open (a gather objective is done only by players standing in it).
  # Phineas's scenes are not played (the boss appears as the circle fills), and nothing of the earlier assessments is
  # spawned. The challenges stand as at the start.
  defp signal("goto", data, %{started: false, complete: false} = state, ctx) do
    case Integer.parse(to_string(boss(data) || "")) do
      {n, ""} when n >= 1 and n <= length(@order) ->
        index = n - 1
        {id, _} = Enum.at(@order, index)
        {_, place} = Enum.at(@gathers, index)
        before = Enum.take(@order, index)
        Logger.info("[Dungeon] Protogames Academy: a tester starts at #{id} (boss #{n})", zone_id: @world)

        passed =
          Enum.map(before, &elem(&1, 1)) ++
            for {i, to} <- Enum.sort(@transfers), i <= index, turnstile = @turnstiles[to], do: turnstile

        state =
          state
          |> Map.merge(%{started: true, departed: true, started_at: now(ctx), place: if(index == 0, do: "start", else: place), killed: before |> Enum.map(&elem(&1, 0)) |> Enum.reverse()})
          |> Map.put(:greeted, @scene_names -- ["intro"])

        {gather, state} = open_gather(index, state)
        {phineas, state} = rest(index, state, ctx)
        {at, yaw} = boss_start(n)

        {[{:public_event, :advance, @event, @initiation, 1}, {:despawn, {:creature_id, @start_button}}] ++
           Enum.flat_map(passed, &ensure(ctx, &1)) ++ gather ++ phineas ++ [{:push, :players, at, loading_screen: true, yaw: yaw}] ++ told(data, "The ready circle of #{id} (boss #{n}) is open."), state}

      _ ->
        {told(data, "Usage: /c script signal goto <1-#{length(@order)}>"), state}
    end
  end

  defp signal("goto", data, state, _ctx),
    do: {told(data, "This run has started: /c instance boss <n> opens a new instance at that boss."), state}
  # (an instance that began before the scene's fields existed, after a reload of the scripts, is given them)
  # `/c scene`: a tester plays, stops, winds and changes the scene at hand; `/c scene use <name>` takes another one
  # (`/c scene list` names them).
  defp signal("scene", data, state, ctx) do
    args = data[:args] || data["args"] || []
    {ui, words} = if match?(["ui" | _], args), do: {["ui"], tl(args)}, else: {[], args}
    command = fn words, state ->
      name = scene_name(state)
      {actions, play} = ScenePlayer.command(ui ++ words, data, play(state), scene_data(name), now(ctx), name: "protogames-" <> name, scenes: {name, @scene_names})
      {actions, Map.put(state, :scene, play)}
    end

    case words do
      ["list"] ->
        {ScenePlayer.tell(data, "Scenes: #{Enum.join(@scene_names, ", ")}. At hand: #{scene_name(state)}. /c scene use <name>"), state}

      ["use", name] when name in @scene_names ->
        if ScenePlayer.real?(play(state)) do
          {ScenePlayer.tell(data, "A scene is playing for real: wait for it to end."), state}
        else
          {stop, state} = select(state, name)
          {shown, state} = command.(["pause"], state)
          {stop ++ ScenePlayer.tell(data, "The scene at hand is #{name}.") ++ shown, state}
        end

      ["use" | _] ->
        {ScenePlayer.tell(data, "No such scene. Scenes: #{Enum.join(@scene_names, ", ")}."), state}

      _ ->
        command.(words, state)
    end
  end
  # `/c script signal ring <Creature2 id>[:<Creature2DisplayInfo id>[:<metres>]]`: a tester looks at another unit in
  # place of the dungeon's ring; it replaces the open one and stays for this instance. With a display (0: the unit's
  # own), the unit is drawn with that model at the unit's own scale (the client scales a model by its Creature2 row);
  # with metres, it stands that far into the floor. `:<count>:<spacing>` after those puts `count` of them there, each
  # `spacing` metres above the last (rings on one another). Without an id, the dungeon's.
  defp signal("ring", data, state, _ctx) do
    numbers = (boss(data) || "") |> to_string() |> String.split(":") |> Enum.map(&Float.parse/1)

    ring =
      if numbers != [] and length(numbers) <= 5 and Enum.all?(numbers, &match?({_, ""}, &1)) do
        [id, display, drop, count, spacing] = Enum.map(numbers, &elem(&1, 0)) |> Kernel.++([0, 0, 1, 0]) |> Enum.take(5)
        if id > 0, do: {trunc(id), if(display > 0, do: trunc(display)), drop, count |> trunc() |> max(1) |> min(8), spacing}
      end

    state = Map.put(state, :ring, ring)

    case Map.get(state, :gather) do
      nil -> {[], state}
      index -> {[{:despawn, {:spawned, :ready_circle}}] ++ ring(state, elem(Enum.at(@gathers, index), 1)), state}
    end
  end

  defp signal("shield_failed", _data, state, ctx), do: fail(state, @cant_hold, "a Shield and Destroy completed", ctx)
  defp signal(_name, _data, state, _ctx), do: {[], state}

  # -- the gauntlet: the group goes on, the next boss appears -------------------------------------

  # On to boss n (index in @order) when the one before it has fallen: the Launcher at once where the next
  # assessment is across the first room, the ready circle at once where it is in the same arena, a transfer the data has
  # no teleporter for after the loot time.
  # (to the Seminar and the Review Zone: the teleporter at once, `teleporter_to/1`)
  defp onward(index, state, ctx) do
    place = @transfers[index]

    case {place && Launcher.stands(place), place && teleporter_to(place)} do
      {{_, _, _} = from, _} ->
        {[{:spawn, Launcher.creature_id(), from, tag: :launcher, level: Launcher.level(), faction: Launcher.faction()}], state}

      {_, {id, at, radius, opts}} ->
        Logger.info("[Dungeon] Protogames Academy: the teleporter to #{place} appears", zone_id: @world)
        # (whoever stands there when it appears is not taken: out, and in again, as with the Launcher)
        standing = for p <- Context.players(ctx), Context.distance(p.position, at) <= radius, do: p.guid
        teleport = %{index: index, place: place, at: at, radius: radius, standing: standing, gone: false}

        {[{:spawn, id, at, [tag: :teleporter, level: 1] ++ opts}, {:public_event, :activate, @event, @turnstiles[place]}, {:timer, {:teleporter, index}, @teleporter_ms}],
         Map.put(state, :teleport, teleport)}

      # (the next assessment is in the same arena, the Seminar's second and third: its ready circle opens at once)
      _ when place == nil ->
        open_gather(index, state)

      _ ->
        {[{:timer, {:next, index}, @loot_ms}], state}
    end
  end

  # -- the teleporters -----------------------------------------------------------------------------

  # The teleporter to `place` (`routes.transfers.teleporter` of the data): `{Creature2 id, where it stands, the radius
  # of its pad, spawn options}`, or nil. The options: the entity type and faction of its Creature2 row (a
  # SimpleCollidable, which the client gives a body a player can stand on; spawned as a NonPlayer it has none).
  defp teleporter_to(place) do
    case get_in(Instances.for_world(@world) || %{}, ["routes", "transfers", "teleporter"]) do
      %{"creature_id" => id, "radius_m" => radius, "from" => %{^place => [x, y, z]}} = t when is_map_key(@turnstiles, place) ->
        opts = for {key, name} <- [entity_type: "entity_type", faction: "faction"], value = t[name], do: {key, value}
        # (how it is turned: `yaw_degrees` of the place, set on the client)
        opts = if is_number(get_in(t, ["yaw_degrees", place])), do: [yaw: t["yaw_degrees"][place] * :math.pi() / 180] ++ opts, else: opts
        {id, {x / 1, y / 1, z / 1}, radius / 1, opts}

      _ ->
        nil
    end
  end

  # Who is on the way through a teleporter: `%{player => place}`.
  defp leaving(state), do: Map.get(state, :leaving, %{})

  # These players take the teleporter to `place`: each starts to dissolve into data at once where they stand; the
  # screen starts to fade to black as long after the dissolve shows as in the welcome scene (its 1.91 s less the
  # 1.5 s start delay of the scene's effect: 0.41 s, `on_timer({:leave_fade, guid})`), and the carry follows the fade
  # as there (`on_timer({:leave_go, guid})`).
  defp leave(guids, place, state) do
    {_, _, fade_ms, go_ms} = leave_effect()
    fade_ms = max(fade_ms - @leave_start_delay_ms, 0)
    actions = Enum.flat_map(guids, &[{:visual_effect, &1, @teleport_visual}, {:timer, {:leave_fade, &1}, fade_ms}, {:timer, {:leave_go, &1}, fade_ms + go_ms}])
    {actions, Map.put(state, :leaving, Enum.reduce(guids, leaving(state), &Map.put(&2, &1, place)))}
  end

  # The welcome scene's way of leaving (`routes.intro` of the data: the players' visual effect, the fade to black and the
  # scene's end): `{visual effect, when the dissolve starts, ms to the fade, ms from the fade to the carry}`.
  defp leave_effect do
    events = get_in(intro(), ["players", "events"]) || []
    visual = Enum.find(events, &is_integer(&1["visual_effect_id"]))
    fade = Enum.find(events, &(&1["fade"] == "out"))

    with %{"at_ms" => v, "visual_effect_id" => id} <- visual, %{"at_ms" => f} when f >= v <- fade, e when is_number(e) and e >= f <- intro()["end_ms"] do
      {id, v, f - v, e - f}
    else
      _ -> {@leave_visual, 0, @leave_fade_ms, @leave_go_ms}
    end
  end

  # The teleporter is done with: it goes and its objective is done.
  defp close_teleporter(place, ctx), do: [{:cancel_timer, {:teleporter, Enum.find_value(@transfers, fn {i, p} -> p == place && i end)}}, {:despawn, {:spawned, :teleporter}}] ++ ensure(ctx, @turnstiles[place])

  # A boss fell (index in @order) while a teleporter still led to him or to a boss before him (a GM's kill): the
  # group is where he was.
  defp pass_teleporter(index, state, ctx) do
    case Map.get(state, :teleport) do
      %{index: i, place: place} when i <= index -> {close_teleporter(place, ctx), state |> Map.delete(:teleport) |> Map.put(:place, place)}
      _ -> {[], state}
    end
  end

  @impl true
  def on_timer({:next, index}, _data, ctx) do
    state = state(ctx)

    if state.complete do
      :ok
    else
      case @transfers[index] do
        nil -> open_gather(index, state)
        place -> {[{:push, :players, arrival(place), [loading_screen: true] ++ facing(place)}, {:timer, {:gather, index}, @arrive_ms}], Map.put(state, :place, place)}
      end
    end
  end

  # The group is where the next assessment is: its ready circle opens.
  def on_timer({:gather, index}, _data, ctx) do
    state = state(ctx)
    if state.complete, do: :ok, else: open_gather(index, state)
  end

  # The teleporter looks who stands in it: each living player who has walked in is carried to the next area. When
  # somebody has gone and nobody, dead or alive, is left nearer to it than to where it leads, it is done and the
  # ready circle of the next assessment opens once the last one has arrived.
  def on_timer({:teleporter, index}, _data, ctx) do
    state = state(ctx)

    case Map.get(state, :teleport) do
      %{index: ^index, place: place, at: at, radius: radius} = t when not state.complete ->
        players = Context.players(ctx)
        to = arrival(place)
        inside = for p <- players, Context.distance(p.position, at) <= radius, do: p.guid
        standing = Enum.filter(t.standing, &(&1 in inside))
        going = for p <- players, p.alive?, p.guid in inside, p.guid not in standing, not Map.has_key?(leaving(state), p.guid), do: p.guid
        # (who is dissolving on the pad has not gone yet: they are still on this side)
        left = for p <- players, Context.distance(p.position, at) < Context.distance(p.position, to), do: p.guid
        gone? = t.gone or going != []
        {carried, state} = leave(going, place, state)

        if gone? and left == [] do
          Logger.info("[Dungeon] Protogames Academy: everybody has taken the teleporter to #{place}", zone_id: @world)
          {carried ++ close_teleporter(place, ctx) ++ [{:timer, {:gather, index}, @arrive_ms}], Map.delete(state, :teleport)}
        else
          {carried ++ [{:timer, {:teleporter, index}, @teleporter_ms}], Map.put(state, :teleport, %{t | standing: standing, gone: gone?})}
        end

      _ ->
        :ok
    end
  end

  # The screen of a player on the way through a teleporter starts to fade.
  def on_timer({:leave_fade, guid}, _data, ctx), do: if(Map.has_key?(leaving(state(ctx)), guid), do: {[{:fade, guid}], state(ctx)}, else: :ok)

  # A player who took a teleporter is carried once the screen is black (the effects on them go behind the loading
  # screen). The group's place is the next area from the first who arrives.
  def on_timer({:leave_go, guid}, _data, ctx) do
    state = state(ctx)
    visual = @teleport_visual

    case Map.pop(leaving(state), guid) do
      {nil, _} -> :ok
      {place, rest} ->
        {phineas, state} = await(place, state, ctx)
        {[{:push, guid, arrival(place), [loading_screen: true] ++ facing(place)}, {:fade_end, guid}, {:visual_effect_end, guid, visual}] ++ phineas, state |> Map.put(:leaving, rest) |> Map.put(:place, place)}
    end
  end

  # Everybody stood in the ready circle: the boss.
  def on_timer({:appear, index}, _data, ctx), do: {spawn_boss(index, ctx), Map.put(state(ctx), :fighting, index)}

  # A ready circle that opened again after a wipe (`on_unit_evade/2`): everybody in the instance is alive and stands
  # in it (looked at once a second: the event's own gather objective is done and counts no more).
  def on_timer({:regather, index}, _data, ctx) do
    state = state(ctx)

    if Map.get(state, :regather) == index and Map.get(state, :gather) == index and not state.complete do
      {_, place} = Enum.at(@gathers, index)
      at = position(place)
      players = Context.players(ctx)

      if players != [] and Enum.all?(players, &(&1.alive? and Context.distance(&1.position, at) <= @regather_m)) do
        shut = if index == length(@order) - 1, do: gate(:close), else: []
        {[{:despawn, {:spawned, :ready_circle}}] ++ shut ++ [{:timer, {:appear, index}, @ready_ms}], state |> Map.put(:gather, nil) |> Map.put(:regather, nil)}
      else
        {[{:timer, {:regather, index}, 1_000}], state}
      end
    else
      :ok
    end
  end

  # Wrathbone's getting up (`rising/2`): a motion of his track, and its end.
  def on_timer({:rise, id, i}, _data, ctx) do
    unit = wrathbone_track(state(ctx))

    case Enum.find(Scene.motions(unit, 0), &(elem(&1, 0) == i)) do
      {_, from, to} -> [{:pose, {:creature_id, id}, Scene.samples(unit, from, to, 1.0)}]
      nil -> :ok
    end
  end

  def on_timer({:risen, id}, _data, _ctx) do
    who = {:creature_id, id}
    [{:set_flags, who, %{passive: false, invulnerable: false, stationary: false}}, {:settle, who}]
  end

  # The welcome scene's timers (`ScenePlayer`). When it ends for real, Phineas and the Cambots are gone: the group is in
  # the first room, beside the first ready circle, which opens, and the clock runs.
  def on_timer({:scene, _, _, _} = name, _data, ctx), do: scene_timer(name, ctx)
  def on_timer({:scene, _} = name, _data, ctx), do: scene_timer(name, ctx)
  # A veteran bomb's blast is over: the unit that cast it goes.
  def on_timer({:blast_over, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  # Somebody who came in after the group had left the saucer is carried to where the group is.
  def on_timer({:catch_up, guid}, _data, ctx) do
    with place when is_binary(place) <- Map.get(state(ctx), :place),
         %{position: at} <- Context.player(ctx, guid),
         to = arrival(place),
         true <- Context.distance(at, to) > @catch_up_m do
      Logger.info("[Dungeon] Protogames Academy: a late arrival is carried to #{place}", zone_id: @world)
      [{:push, guid, to, loading_screen: true}]
    else
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp scene_timer(name, ctx) do
    state = state(ctx)
    play = play(state)
    which = scene_name(state)
    scene = ScenePlayer.scene(play, scene_data(which))

    case {which == "intro" and not state.departed, ScenePlayer.timer(name, play, scene, now(ctx))} do
      # (Phineas's scene at a ready circle is over: he stays where it left him, and the boss appears)
      # (unless it appeared already, at the scene's mark)
      {false, {:ended, _unstage, play}} ->
        appear = if is_integer(scene["circle"]) and Map.get(state, :marked) != which, do: [{:timer, {:appear, scene["circle"]}, @ready_ms}], else: []
        {appear, Map.put(state, :scene, %{play | staged: true})}

      # (the scene's mark, `mark_ms`: the boss of its circle appears now, while Phineas goes on)
      {false, {:mark, play}} ->
        appear = if is_integer(scene["circle"]), do: [{:timer, {:appear, scene["circle"]}, 1}], else: []
        {appear, state |> Map.put(:scene, play) |> Map.put(:marked, which)}

      {true, {:ended, actions, play}} ->
        # (a full-screen effect the scene put on the players goes behind the loading screen)
        {gather, state} = open_gather(0, state)
        depart = [{:push, :players, position("start"), [loading_screen: true] ++ facing("start")}] ++ gather
        {actions ++ depart ++ ScenePlayer.screens_off(scene), state |> Map.merge(%{started_at: now(ctx), departed: true, place: "start"}) |> Map.put(:scene, play)}

      {_, {actions, play}} ->
        {actions, Map.put(state, :scene, play)}

      _ ->
        :ok
    end
  end

  # The gate of Wrathbone's arena (`doors` of the data): a Door unit that stands for the gate the client's map draws
  # there (its prop, `active_prop_id`: the client plays the prop's open and closed states for the unit's). Open from the
  # start; shut for the fight, from the moment the last ready circle is filled; open again on a wipe and when he falls
  # (GitHub #2281: the exit portal stands inside it, and a player left outside could not reach it).
  defp gate do
    for %{"creature_id" => id, "position" => [x, y, z]} = d <- (Instances.for_world(@world) || %{})["doors"] || [] do
      prop = if is_integer(d["active_prop_id"]), do: [active_prop_id: d["active_prop_id"]], else: []
      {:spawn, id, {x / 1, y / 1, z / 1}, [door: true, tag: :gate, yaw: (d["yaw"] || 0) / 1] ++ prop}
    end ++ gate(:open)
  end

  defp gate(to), do: [{:door, {:spawned, :gate}, to}]

  # All four stations stand from the start; checkpoint/1 selects the group's wake.
  defp holocrypts do
    case Instances.for_world(@world) do
      %{"routes" => %{"holocrypts" => %{"creature_id" => id, "stations" => stations}}} ->
        for %{"position" => [x, y, z]} = s <- stations, do: {:spawn, id, {x / 1, y / 1, z / 1}, tag: :holocrypt, yaw: (s["yaw"] || 0) / 1}

      _ ->
        []
    end
  end

  defp spawn_boss(index, ctx) do
    difficulty = if state(ctx).difficulty == 1, do: :veteran, else: :normal
    {id, objective} = Enum.at(@order, index)
    Logger.info("[Dungeon] Protogames Academy: #{id} appears", zone_id: @world)
    # The boss's assessment opens as it first appears: its objective, and with it Phineas's line for it (the
    # talking heads of `talking_heads.json` that play as an objective opens; nothing opened it before, and they were
    # never heard: a tester on the client, 2026-12-07). A boss in `@openings` then waits for the line to end.
    first? = objective_status(ctx, objective) not in [:active, :succeeded]
    open = if first?, do: [{:public_event, :activate, @event, objective}], else: []
    waits? = first? and id in @openings
    pulled? = id in @pulled
    # Each appears with its model's own birth sequence (the create flag UseDefaultBirthSequence), not at once.
    # Wrathbone appears where and as his scene has him (`rise/1`: `routes.scenes.wrathbone`, a tester's place for it).
    rise = rise(state(ctx))

    Enum.flat_map(Expedition.phase_actions(@world, index + 1, difficulty), fn
      {:spawn, id, _at, %{} = opts} when id in @wrathbone_ids and rise != nil ->
        [{:spawn, id, elem(rise, 0), Map.merge(opts, %{birth: true, yaw: elem(rise, 1)})}] ++ rising(id, state(ctx))

      # A boss that waits for its line appears out of combat and is told to (its script's `opening`): it attacks
      # when the line ends, or when someone strikes it or comes within its aggro range first.
      {:spawn, id, at, %{} = opts} when waits? ->
        [{:spawn, id, at, Map.merge(opts, %{birth: true})}, {:signal, {:creature_id, id}, :opening, nil}]

      # A boss pulled as any creature is (`@pulled`) appears out of combat and waits, facing its ready circle where the
      # data gives it no way to face (a tester on the client, 2026-12-10: Super-Invulnotron faced away from it).
      {:spawn, id, at, %{} = opts} when pulled? ->
        [{:spawn, id, at, opts |> Map.merge(%{birth: true}) |> facing_circle(at, index)}]

      # A boss appears already in combat, on the nearest living player: nobody has to pull it (a tester's review of
      # reference videos; Wrathbone, above, starts when his scene lets him go).
      {:spawn, id, at, %{} = opts} ->
        [{:spawn, id, at, Map.merge(opts, %{birth: true, aggro: true})}]

      other ->
        [other]
    end) ++ open
  end

  defp facing_circle(opts, at, index) do
    {_, place} = Enum.at(@gathers, index)

    if (Map.get(opts, :yaw) || 0) == 0,
      do: Map.merge(opts, Map.new(toward(at, position(place)))),
      else: opts
  end

  # Wrathbone gets up as his scene has it (`routes.scenes.wrathbone`, its first unit's track): until its last key he
  # is not to be fought (he attacks nobody, takes no damage and stands where the track has him), each motion of the
  # track starts at its time, and at the last key he is an ordinary boss there (`:risen`).
  defp rising(id, state) do
    who = {:creature_id, id}
    unit = wrathbone_track(state)
    last = unit |> Scene.keys() |> List.last() |> Map.get("at_ms", 0)

    [{:set_flags, who, %{passive: true, invulnerable: true, stationary: true}}, {:hold, who, max(round(last), 1)}] ++
      for({i, from, _to} <- Scene.motions(unit, 0), do: {:timer, {:rise, id, i}, max(round(from), 1)}) ++
      [{:timer, {:risen, id}, max(round(last), 1)}]
  end

  defp wrathbone_track(state), do: state |> scene_of("wrathbone") |> Scene.units() |> hd()

  # Where a player who is carried to `place` is put down: the area's own arrival point where the data has one
  # (`routes.transfers.arrive`), else its gather volume.
  defp arrival(place) do
    case Instances.for_world(@world) do
      %{"routes" => %{"transfers" => %{"arrive" => %{^place => [x, y, z]}}}} -> {x / 1, y / 1, z / 1}
      _ -> position(place)
    end
  end

  # The way a player faces on arriving in `place` (after the welcome, or by a teleporter): toward its first ready circle (`positions`), where
  # Phineas waits. Nothing where the two are one place.
  # (the first room: from where the welcome sets the group down, toward its first ready circle)
  defp facing("start"), do: toward(position("start"), position("iruki"))
  defp facing(place), do: toward(arrival(place), position(place))

  defp toward({ax, _, az}, {px, _, pz}) do
    if abs(px - ax) + abs(pz - az) > 0.5, do: [yaw: :math.atan2(-(px - ax), -(pz - az))], else: []
  end

  defp position(place) do
    case Instances.for_world(@world) do
      %{"routes" => %{"transfers" => %{"positions" => %{^place => [x, y, z]}}}} -> {x / 1, y / 1, z / 1}
      _ -> raise ArgumentError, "no transfer position #{place}"
    end
  end

  # -- deaths, kills ---------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    state = %{state(ctx) | deaths: state(ctx).deaths + 1}
    Logger.info("[Dungeon] Protogames Academy: #{player.name} died (#{state.deaths} deaths)", zone_id: @world)
    {immortal, state} = fail(state, @immortal, "#{player.name} died", ctx)
    {deathless, state} = fail(state, @deathless, "#{player.name} died", ctx)
    {immortal ++ deathless, state}
  end

  def on_unit_death(%{type: :creature, creature_id: id}, _killer, ctx) do
    state = state(ctx)

    cond do
      id in @botherbots and state.difficulty == 1 ->
        bots = state.bots + 1
        {if(bots <= @bot_goal, do: [{:public_event, :advance, @event, @bother_bots, 1}], else: []), %{state | bots: bots}}

      id in @flamelings and state.difficulty == 1 ->
        t = now(ctx)
        recent = [t | Enum.filter(state.flamelings, &(t - &1 <= @flameling_window_ms))]

        if length(recent) >= @flameling_goal and not MapSet.member?(state.lost, @flameling_finisher) do
          Logger.info("[Dungeon] Protogames Academy: #{@flameling_goal} Flamelings in ten seconds", zone_id: @world)
          {[{:public_event, :advance, @event, @flameling_finisher, @flameling_goal}], %{state | flamelings: [], lost: MapSet.put(state.lost, @flameling_finisher)}}
        else
          {[], %{state | flamelings: recent}}
        end

      true ->
        :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # A wipe: the boss of the fight under way lost its targets and resets. It and what its assessment brought go, the
  # gate of the last arena opens, and its ready circle is there again; the fight starts anew when everybody stands in
  # it (`{:regather, index}`). Phineas does not do his scene again: only the boss appears.
  @impl true
  def on_unit_evade(%{creature_id: id}, ctx) do
    state = state(ctx)
    index = Map.get(state, :fighting)

    if is_integer(index) and not state.complete and id in boss_ids(index) do
      Logger.info("[Dungeon] Protogames Academy: a wipe on #{elem(Enum.at(@order, index), 0)}: its ready circle opens again", zone_id: @world)
      {_, place} = Enum.at(@gathers, index)
      open = if index == length(@order) - 1, do: gate(:open), else: []
      rise = for boss <- boss_ids(index), n <- 0..8, do: {:cancel_timer, {:rise, boss, n}}
      risen = for boss <- boss_ids(index), do: {:cancel_timer, {:risen, boss}}

      {[{:despawn, {:spawned, :"phase_#{index + 1}"}}, {:cancel_timer, {:appear, index}}] ++ rise ++ risen ++ open ++ ring(state, place) ++ [{:timer, {:regather, index}, 1_000}],
       state |> Map.put(:fighting, nil) |> Map.put(:gather, index) |> Map.put(:regather, index)}
    else
      :ok
    end
  end

  # The boss of assessment `index`, on either difficulty (`encounters` of the data, in the order of `@order`).
  defp boss_ids(index) do
    case Enum.at((Instances.for_world(@world) || %{})["encounters"] || [], index) do
      %{"creature_id" => %{} = ids} -> Map.values(ids)
      %{"creature_id" => id} when is_integer(id) -> [id]
      _ -> []
    end
  end

  # More than six Melee Mechs at once: Scrapyard Cleanup (veteran 4934, the same count on normal for the record).
  @impl true
  def on_add_to_map(%{type: :creature, creature_id: id}, ctx) when id in @mechs do
    present = Enum.sum(for mech <- @mechs, do: length(Enum.filter(Context.creatures(ctx, mech), & &1.alive?)))
    if present > @mech_limit, do: fail(state(ctx), @cleanup, "#{present} Melee Mechs at once", ctx), else: :ok
  end

  # A player who enters (or comes back in) once the group has left the saucer: the saucer's Start Button is gone and
  # nothing there leads on, so they are carried to the group's room (`on_timer({:catch_up, guid})`, once their client
  # is in the world). Guess: retail's way back in is in no source we have.
  def on_add_to_map(%{type: :player, guid: guid} = player, ctx) do
    state = state(ctx)
    catch_up = if is_binary(Map.get(state, :place)), do: [{:timer, {:catch_up, guid}, @catch_up_ms}], else: []
    # (the Seminar's role holograms are those of the first player's faction: they appear with that player)
    {tutors, state} = if Map.get(state, :tutors), do: {[], state}, else: {tutors(player), Map.put(state, :tutors, true)}
    {catch_up ++ tutors, state}
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # The role holograms of the Seminar (`routes.tutors` of the data): the TANK, HEALER and DPS hologram of the player's
  # faction, each standing `stand_m` above the foot of its Holobase (a SimpleCollidable: players stand on it).
  defp tutors(player) do
    side = if Map.get(player, :faction) == @dominion, do: "dominion", else: "exile"

    case get_in(Instances.for_world(@world) || %{}, ["routes", "tutors"]) do
      %{"holobase" => base, "stations" => stations} = tutors ->
        up = (tutors["stand_m"] || 0) / 1

        stations
        |> Enum.with_index()
        |> Enum.flat_map(fn {%{"position" => [x, y, z]} = s, i} ->
          yaw = (s["yaw"] || 0) / 1
          opts = [tag: :tutor, yaw: yaw]
          at = {x / 1, y + up, z / 1}

          # (the hologram is held where it is put, `:still`: left to itself the client stands a creature on the ground
          # under it, which is the floor inside the base)
          hologram =
            if is_integer(s[side]) do
              [
                {:spawn, s[side], at, [tag: {:tutor, i}, yaw: yaw, faction: 219]},
                {:pose, {:spawned, {:tutor, i}}, [{0, at, {x - :math.sin(yaw), y + up, z - :math.cos(yaw)}}], :still}
              ]
            else
              []
            end

          [{:spawn, base, {x / 1, y / 1, z / 1}, opts ++ [entity_type: 32, faction: 219]}] ++ hologram
        end)

      _ ->
        []
    end
  end

  defp tutor_stations, do: get_in(Instances.for_world(@world) || %{}, ["routes", "tutors", "stations"]) || []

  # -- challenges from creature spells -------------------------------------------------------------

  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    with objective when is_integer(objective) <- @hits[spell4_id],
         true <- Enum.any?(hit, &(Context.player(ctx, &1) != nil)) do
      fail(state(ctx), objective, "spell #{spell4_id} hit a player", ctx)
    else
      _ -> :ok
    end
  end

  # -- the end: Wrathbone down -------------------------------------------------------------------------

  defp finish(state, ctx) do
    elapsed = now(ctx) - state.started_at
    in_time? = elapsed <= @bonus_minutes * 60_000

    Logger.info("[Dungeon] Protogames Academy cleared in #{div(elapsed, 1000)} s (timer bonus #{in_time?}, #{state.deaths} deaths)", zone_id: @world)

    actions =
      ensure(ctx, 4346) ++
        if(in_time?, do: [{:public_event, :advance, @event, @timer_bonus, 1}], else: []) ++
        [{:public_event, :complete, @event, :success}, {:cancel_timers}, {:despawn, {:spawned, :ready_circle}}, {:despawn, {:spawned, :teleporter}}] ++ exit_portal() ++
        # The gate opens once he is down (GitHub #2281): the exit portal stands inside the arena, and a player left
        # outside when it shut (a late arrival, or one not in the ready circle) could not reach it.
        gate(:open)

    {actions, %{state | complete: true}}
  end

  # The way out: the exit portal appears near where the last ready circle was (`routes.transfers.exit` of the data), once.
  defp exit_portal do
    case get_in(Instances.for_world(@world) || %{}, ["routes", "transfers", "exit"]) do
      %{"creature_id" => id, "position" => [x, y, z]} = e ->
        opts = for {key, name} <- [entity_type: "entity_type", faction: "faction"], value = e[name], do: {key, value}
        [{:spawn, id, {x / 1, y / 1, z / 1}, [tag: :exit, yaw: (e["yaw_degrees"] || 0) * :math.pi() / 180] ++ opts}]

      _ ->
        []
    end
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0
    won = MapSet.difference(MapSet.new(@challenges), s.lost) |> MapSet.size()

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx),
        duration_s: div(now(ctx) - s.started_at, 1000),
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: won,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] Protogames Academy event finished: #{result}, medal #{medal} (#{points} points), #{s.deaths} deaths", zone_id: world)

    # A run that came in by the group finder is over: MatchFinished to the members (a no-op for a run by command).
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}]
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # -- the event's objectives ---------------------------------------------------------------------------

  # A main objective done whatever the order the group took: activated if it wasn't, then completed.
  defp ensure(ctx, objective) do
    case objective_status(ctx, objective) do
      :succeeded -> []
      :active -> [{:public_event, :advance, @event, objective, 1}]
      _ -> [{:public_event, :activate, @event, objective}, {:public_event, :advance, @event, objective, 1}]
    end
  end

  defp objective_status(ctx, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event],
         %{status: status} <- event.objectives[objective],
         do: status,
         else: (_ -> nil)
  end

  # A medal objective lost (once): the event fails the objective, the stream hears of it.
  defp fail(state, objective, reason, _ctx) do
    if MapSet.member?(state.lost, objective) or state.complete do
      {[], state}
    else
      Logger.info("[Dungeon] Protogames Academy: challenge #{objective} lost: #{reason}", zone_id: @world)

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Protogames Academy",
        mechanic: "challenge #{objective}",
        outcome: "failed"
      })

      {[{:public_event, :fail, @event, objective}], %{state | lost: MapSet.put(state.lost, objective)}}
    end
  end
end

defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Launcher do
  @moduledoc """
  The Launcher of the first room (Creature2 67539 "[UPJ] Room 1 - Launcher [DNT]", an invisible unit): it
  appears in the middle of the room when its boss falls, stays where it is, and throws whoever steps into
  its circle over to the next assessment, until everybody is over.

  Its spells are the client's (derived, Spell4 and Spell4Effects): Launcher (Telegraph) 76175, a 10 m
  circle (TelegraphDamage 14043) with no end (duration 0xFFFFFFFF), proxies Launcher (Launch) 77524 on
  what stands in it after 500 ms; the Launch is a ForcedMove of kind 9 (to a unit) that takes 3 s, with
  40.0 in dataBits06, and an AbilityRestriction for the same 3 s. Both reach 200 m.

  What a player who ran the dungeon on the live servers remembers (the flight, `routes.transfers.launcher`
  of the data): the circle is there the moment the boss dies, in the middle of the room, and neither moves
  nor follows anybody; the throw takes about 3 s, the player turns twice on the way, and just above the
  fence of the room it leaves the path has a second point a little to the right of the first.

  The pipeline casts the telegraph and the Launch (the client draws them and restricts the abilities) but
  sends no ForcedMove for a player target (`Spell.SupportEffects` moves creatures only), so the server
  flies the player (`{:push, ..., flight: ...}`: the unit's control taken, the keys of NexusForever's forced movement
  along the arc, falling and turning 2.3 times (the Launch's dataBits08), the landing, the control given back).

    * every 500 ms (the telegraph's delay) each living player who has stepped into its 10 m circle is
      thrown. Whoever stands there when it appears (beside the boss that just fell, and its loot) is not:
      they step out and in again (ours: guess);
    * when nobody, dead or alive, is left nearer to it than to where it throws, it tells the map script
      (`group_over`) and is gone. A group that wipes on the next boss wakes at the Holo-Crypt of that
      boss's platform (`BezgelorWorld.Scripts.ProtogamesAcademy.checkpoint/1`).
  """
  use BezgelorWorld.Script, creature: 67_539

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.Context

  @world 3173
  @creature 67_539
  @telegraph 76_175
  @launch 77_524
  # (the Creature2 row's level and faction, derived)
  @level 10
  @faction 1322
  # (TelegraphDamage 14043, the telegraph's 500 ms delay and the Launch's 3000 ms: derived)
  @radius 10.0
  @watch_ms 500
  @launch_ms 3_000

  @doc "The Launcher's creature."
  def creature_id, do: @creature

  @doc "Its level and faction (the Creature2 row's)."
  def level, do: @level
  def faction, do: @faction

  @doc "How long a throw takes (ms)."
  def launch_ms, do: @launch_ms

  @doc "Where the Launcher that throws to `place` stands (`routes.transfers.launcher.from`), or nil."
  def stands(place) do
    case data() do
      %{"from" => %{^place => [x, y, z]}} -> {x / 1, y / 1, z / 1}
      _ -> nil
    end
  end

  @doc "The flight of a throw (`routes.transfers.launcher.flight`), as `{:push, ...}` takes it."
  def flight do
    f = (data() || %{})["flight"] || %{}

    hitch =
      case f["hitch"] do
        %{"after_m" => a, "right_m" => r} -> %{after_m: a / 1, right_m: r / 1}
        _ -> nil
      end

    %{ms: @launch_ms, height: (f["height"] || 0) / 1, spins: f["spins"] || 0, hitch: hitch, fall_damage: f["fall_damage"] == true}
  end

  defp data, do: get_in(Instances.for_world(@world) || %{}, ["routes", "transfers", "launcher"])

  # The place this Launcher throws to: the one whose Launcher stands where it is, and where the throw
  # comes down (`land`, or the gather volume of the place).
  defp throw_from(here) do
    with %{"from" => from} = launcher <- data(),
         %{"routes" => %{"transfers" => %{"positions" => positions}}} <- Instances.for_world(@world),
         {place, _} <- Enum.find(from, fn {_, [x, y, z]} -> Context.distance(here, {x / 1, y / 1, z / 1}) <= 1.0 end),
         [x, y, z] <- (launcher["land"] || %{})[place] || positions[place] do
      {place, {x / 1, y / 1, z / 1}}
    else
      _ -> nil
    end
  end

  @impl true
  def on_load(ctx) do
    with %{position: here} <- owner(ctx),
         {place, to} <- throw_from(here) do
      {[
         {:set_flags, :self, %{invulnerable: true, passive: true, stationary: true}},
         {:auto_attack, :self, false},
         {:cast, :self, @telegraph, :self},
         {:timer, :watch, @watch_ms}
       ], %{place: place, to: to, thrown: false, standing: standing(ctx, here)}}
    else
      _ -> {[{:despawn, :self}], %{place: nil, to: nil, thrown: false, standing: []}}
    end
  end

  # The players inside the circle.
  defp standing(ctx, here), do: for(p <- Context.players(ctx), Context.distance(p.position, here) <= @radius, do: p.guid)

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = state(ctx)

    with %{position: here} <- owner(ctx),
         %{to: {_, _, _} = to} <- s do
      players = Context.players(ctx)
      inside = standing(ctx, here)
      # (who stood in it when it appeared, until they have stepped out)
      standing = Enum.filter(s.standing, &(&1 in inside))
      thrown = for p <- players, p.alive?, p.guid in inside, p.guid not in standing, do: p.guid
      # (dead or alive: a body on this side is somebody who has still to come over)
      left = for p <- players, p.guid not in thrown, Context.distance(p.position, here) < Context.distance(p.position, to), do: p.guid
      thrown? = s.thrown or thrown != []

      throws = Enum.flat_map(thrown, &[{:cast, :self, @launch, &1}, {:push, &1, to, flight: flight()}])

      if thrown? and left == [] do
        {throws ++ [{:signal, :map, "group_over", %{"place" => s.place}}, {:despawn, :self}], %{s | thrown: true, standing: standing}}
      else
        {throws ++ [{:timer, :watch, @watch_ms}], %{s | thrown: thrown?, standing: standing}}
      end
    else
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.ProtogamesAcademy.FlameWave do
  @moduledoc """
  A Flame Wave (Creature2 67620 "Flame Wave - Invis Unit"), one of the red bands that cross Gromka's room. It is
  the positional unit of the field's base (Spell4Base 52401 `creature2IdPositionalAoe`), a field unit the client
  knows as a Simple entity (CreationTypeEnum 10, `Spell.FieldUnit`), so Gromka spawns it as one, facing across
  the room (`Scripts.ProtogamesAcademy.Gromka`: her rows of waves).

  It walks straight ahead at the speed of Flame Wave (Move) (Spell4 76222: a ForcedMove forward of 90 m in 15 s,
  dataBits01 and dataBits03, 6 m/s) the 85 m across the room to its far wall (the rows' length, measured on the
  client), about 14.2 s, and is gone. (A tester timed the crossing in the reference videos at 12.5 to 13 s, which
  would be 6.7 m/s; the row's speed is used.)

  The field (76221: TelegraphDamage 14068, a box 10 m across and 2 m along its way, its middle 1.5 m behind the unit
  (zPositionOffset -1.5), 0.5 m up and down) deals its damage every 0.5 s (its tickTime). Checked only then, a band
  that moves 3.3 m between two checks let a player running into it through untouched (a tester, 2026-12-07: "very
  inconsistent"). So the wave looks every 0.1 s and casts the field the moment a player is inside it who it has not
  burned in the last 0.5 s, sparing (`spared:`) every player it burned more recently: each player is burned on their
  own clock, at most once every 0.5 s, and nobody gets lucky between two looks (designed: a player would need to
  move 40 m/s against the band to skip its 4 m).

  The unit does not follow the floor (no terrain for the room; a unit in retail would stand on it), and the field's
  box reaches only 0.5 m up and down, so a player in a dip of the floor was under it (a tester, 2026-12-07). The wave
  therefore finds the players itself, on the ground the box covers and within 3 m up or down of it (designed: a dip
  or a rise of the floor, not another level of the room), and the cast burns exactly them (`flat: true`, sparing
  every other player).

  The field is also cast every 0.5 s whoever is inside, sparing every player: the cast is what the client draws, so
  without it the band showed only when it burned someone (a tester, 2026-12-07).
  The field's rows are gated on the difficulty (Prerequisite 14409 / 14893), which it takes from the instance.
  """
  use BezgelorWorld.Script, creature: 67_620

  alias BezgelorWorld.Script.Context

  @field 76_221
  @move 76_222
  # (the rows' length across the room, from `at` to `to` of Gromka's `extra.wave.rows`, measured on the client)
  @walk_m 85.0
  # (m/s, when the Move row is not in the tables: 90 m in 15 s)
  @speed 90 / 15
  @look_ms 100
  @tick_ms 500
  # (the field's box, TelegraphDamage 14068: half across, half along, its middle ahead of the unit (behind it: zPositionOffset), up and down; and a
  # player's reach into it)
  # (param00 10 and param02 2 are the band's whole width and depth, as the client draws it: a player between two
  # waves of the rows beside one another, 15.4 m apart, stands outside both (a tester, 2026-12-07). The server's
  # box test reads them as half-sizes, 20 m by 4 m, so the wave, not the cast, decides who is inside.)
  @half_across 5.0
  @half_along 1.0
  @ahead -1.5
  # (up and down: the floor under the wave, its dips and rises; the box's own 0.5 m is measured from a floor the unit
  # does not follow)
  @height 3.0
  # (the player's whole hit radius, 1 m, past the drawn edge: with half of it, 0.5 m, a player a step inside the band
  # was not burned, a tester 2026-12-07; designed)
  @reach 1.0

  @doc "Where a wave at `position` facing `yaw` ends its walk: `@walk_m` straight ahead."
  def destination({x, y, z}, yaw), do: {x - :math.sin(yaw) * @walk_m, y, z - :math.cos(yaw) * @walk_m}

  @doc "Its speed in m/s: Flame Wave (Move)'s ForcedMove, its distance (dataBits01) in its time (dataBits03)."
  def speed do
    case BezgelorWorld.Script.SpellRows.rows(@move, 3) do
      [%{dataBits03: ms} = row | _] when is_integer(ms) and ms > 0 -> BezgelorWorld.Script.SpellRows.float(row.dataBits01) * 1000 / ms
      _ -> @speed
    end
  end

  # How long the walk takes, ms.
  defp cross_ms, do: round(@walk_m / speed() * 1000)

  @impl true
  def on_load(ctx) do
    case owner(ctx) do
      %{position: {_, _, _} = position} = unit ->
        yaw = elem(unit[:rotation] || {0.0, 0.0, 0.0}, 0)
        difficulty = (Context.instance(ctx) || %{})[:difficulty] || 0

        {[
           {:set_flags, :self, %{invulnerable: true, passive: true, stationary: false, untargetable: true, difficulty: difficulty}},
           {:auto_attack, :self, false},
           {:move_to, :self, destination(position, yaw), speed()},
           {:timer, :sweep, @look_ms}
         ], %{ticks: 0, burned: %{}}}

      _ ->
        {[{:despawn, :self}], %{ticks: 0, burned: %{}}}
    end
  end

  @impl true
  def on_timer(:sweep, _data, ctx) do
    s = state(ctx)
    ticks = s.ticks + 1

    if ticks * @look_ms > cross_ms() do
      {[{:despawn, :self}], %{s | ticks: ticks}}
    else
      now = System.monotonic_time(:millisecond)
      cooling = for {guid, at} <- s.burned, now - at < @tick_ms, do: guid
      due = inside(ctx) -- cooling

      everyone = for %{guid: guid} <- Context.players(ctx), do: guid
      # (monotonic time can be negative: nothing shown yet is its own case)
      shown? = case Map.get(s, :shown_at), do: (nil -> true; at -> now - at >= @tick_ms)

      cond do
        due != [] ->
          {[{:cast, :self, @field, :self, spared: everyone -- due, flat: true}, {:timer, :sweep, @look_ms}],
           s |> Map.merge(%{ticks: ticks, burned: Map.merge(s.burned, Map.new(due, &{&1, now}))}) |> Map.put(:shown_at, now)}

        # (drawn for everyone to see, burning nobody)
        shown? ->
          {[{:cast, :self, @field, :self, spared: everyone}, {:timer, :sweep, @look_ms}], s |> Map.put(:ticks, ticks) |> Map.put(:shown_at, now)}

        true ->
          {[{:timer, :sweep, @look_ms}], %{s | ticks: ticks}}
      end
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The living players inside the field's box where the wave stands now.
  defp inside(ctx) do
    case owner(ctx) do
      %{position: {x, y, z}} = unit ->
        yaw = elem(unit[:rotation] || {0.0, 0.0, 0.0}, 0)
        {fx, fz} = {-:math.sin(yaw), -:math.cos(yaw)}
        {cx, cz} = {x + fx * @ahead, z + fz * @ahead}

        for %{alive?: true, position: {px, py, pz}, guid: guid} <- Context.players(ctx),
            abs(py - y) < @height,
            along = (px - cx) * fx + (pz - cz) * fz,
            across = (px - cx) * fz - (pz - cz) * fx,
            abs(along) <= @half_along + @reach and abs(across) <= @half_across + @reach,
            do: guid

      _ ->
        []
    end
  end
end

defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Shrapnel do
  @moduledoc """
  A Magma Shard (Creature2 68095 "Rock Shrapnel"), thrown by Wrathbone's Magma Rock: Wrathbone's script spawns eight
  on the edge of the rock's 5 m circle (a tester's review of reference footage, 2026-12-11), facing 45 degrees apart and
  out from its middle, and each flies straight ahead along its own facing. Their flight is
  the Move Angle spells' (77005-77031: a ForcedMove of 30 m in 3 s, dataBits01 and dataBits03; derived), over the
  ground (the map's terrain, every 2 m: Wrathbone's room is a bowl, and a level flight went under its rising floor, a
  tester, 2026-12-11), and no farther than 1 m past the room's edge (`script_data`, from Wrathbone's script); then it is
  gone. On the way it holds Spell4 77004 (cast once: its 2 m circle and its fire, an endless aura), and hurts with Magma Shard
  77006 the players within it, from where it starts: a player is hit by one shard of a rock at most (designed: when all
  eight started stacked on the landing spot, 77004's own repeating proxy, cast afresh each tick, hit a player standing
  there 40 times; a tester, 2026-12-11, was killed by one rock). The shards of a rock tell each other whom they hit, by
  its landing spot.
  """
  use BezgelorWorld.Script, creature: 68_095

  alias BezgelorWorld.Script.Context

  @circle 77_004
  @shard 77_006
  @radius_m 2.0
  # (30 m in 3 s)
  @run_m 30.0
  @fly_ms 3_000
  @tick_ms 500
  # (a point of its path every this many metres, on the ground)
  @step_m 2.0

  @doc "Where a shard at `position` facing `yaw` ends its flight: `@run_m` straight ahead."
  def destination({x, y, z}, yaw), do: {x - :math.sin(yaw) * @run_m, y, z - :math.cos(yaw) * @run_m}

  @doc """
  Its path from `position` facing `yaw`: a point every `@step_m` of its `@run_m`, at the ground's height (`ground`, a
  function of x and z giving nil where it is not known: the height it started at), ending at the first point past
  `edge_m` from `center` when a room is given (nil: all of it).
  """
  def path({x, y, z}, yaw, ground, room \\ nil) do
    steps = round(@run_m / @step_m)
    # (a rock that lands outside the room's circle shows the circle is wrong there: a player stood on that spot, 64 m
    # from the middle, a tester's mark 14, 2026-12-11, and every shard was gone at once. No edge for its shards)
    room = if room && outside?(room, x, z), do: nil, else: room

    1..steps
    |> Enum.map(fn i ->
      d = @run_m * i / steps
      {px, pz} = {x - :math.sin(yaw) * d, z - :math.cos(yaw) * d}
      {px, ground.(px, pz) || y, pz}
    end)
    |> Enum.reduce_while([], fn {px, _, pz} = p, acc ->
      case room do
        %{} -> if outside?(room, px, pz), do: {:halt, [p | acc]}, else: {:cont, [p | acc]}
        _ -> {:cont, [p | acc]}
      end
    end)
    |> Enum.reverse()
  end

  @impl true
  def on_load(ctx) do
    case owner(ctx) do
      %{position: {_, _, _} = position} = unit ->
        yaw = elem(unit[:rotation] || {0.0, 0.0, 0.0}, 0)
        speed = @run_m * 1000 / @fly_ms
        world = ctx.world_id
        path = path(position, yaw, &BezgelorData.Terrain.height_at(world, &1, &2), room(ctx))
        # (cut short at the room's edge: gone when it gets there)
        fly_ms = round(@fly_ms * length(path) / round(@run_m / @step_m))

        {[
           {:set_flags, :self, %{invulnerable: true, passive: true, untargetable: true}},
           {:auto_attack, :self, false},
           {:move_path, :self, path, speed},
           # (it hurts from where it starts, on the rock circle's edge: its first look at once)
           {:timer, :tick, 1}
         ], %{ms: -@tick_ms, origin: origin(ctx) || position, hit: [], fly_ms: fly_ms}}

      _ ->
        :ok
    end
  end

  # (its held circle goes with it)
  @impl true
  def on_timer(:tick, _data, ctx) do
    s = state(ctx)
    ms = s.ms + @tick_ms

    if ms >= Map.get(s, :fly_ms, @fly_ms) do
      {[{:despawn, :self}], %{s | ms: ms}}
    else
      victims =
        case owner(ctx) do
          %{position: {_, _, _} = at} -> for p <- Context.players_in_range(ctx, at, @radius_m), p.alive?, p.guid not in s.hit, do: p.guid
          _ -> []
        end

      told = if victims == [], do: [], else: [{:signal, {:creature_id, 68_095}, :shard_hit, %{origin: s.origin, guids: victims}}]
      # (its circle cast once, at its first look: 77004 lasts until it goes, its fire on the shard with it. Cast again
      # every look, each cast took the last one's aura down, and the fire never showed, a tester, 2026-12-11)
      lit = if ms == 0, do: [circle()], else: []
      {lit ++ for(v <- victims, do: {:cast, :self, @shard, v}) ++ told ++ [{:timer, :tick, @tick_ms}], %{s | ms: ms, hit: s.hit ++ victims}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_signal(name, data, ctx) when is_binary(name), do: on_signal(String.to_atom(name), data, ctx)

  def on_signal(:shard_hit, %{origin: origin, guids: guids}, ctx) do
    s = state(ctx)
    if is_map(s) and Map.get(s, :origin) == origin, do: {[], %{s | hit: Enum.uniq(s.hit ++ guids)}}, else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp outside?(%{arena: arena, slack_m: slack}, x, z), do: not BezgelorCore.Arena.within?(arena, {x, z}, slack)
  defp outside?(%{center: {cx, _, cz}, edge_m: edge}, x, z), do: :math.sqrt((x - cx) ** 2 + (z - cz) ** 2) > edge

  # The landing spot of its rock, shared by the eight (`script_data`), or nil.
  defp origin(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{spawn_def: %{script_data: %{origin: {_, _, _} = origin}}} -> origin
      _ -> nil
    end
  end

  # The room it may not leave by more than 1 m, from its spawner (`script_data`), or nil.
  defp room(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{spawn_def: %{script_data: %{room: %{arena: %{}, slack_m: s} = room}}} when is_number(s) -> room
      %{spawn_def: %{script_data: %{room: %{center: {_, _, _}, edge_m: e} = room}}} when is_number(e) -> room
      _ -> nil
    end
  end

  # (its circle shows; its own repeating proxy of 77006 is left out: the shard picks whom it hurts)
  defp circle, do: {:cast, :self, @circle, :self, skip_proxies: [@shard]}
end

defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Flameling do
  @moduledoc """
  A Flameling (Creature2 67977 / 71229), Wrathbone's swarm: its death tells him (the swarm ends with the last one);
  when the transition ends and it lives it detonates (Spell4 76781 "Adds (Detonate)") and is gone.

  Detonate has no telegraph: its row 199270 takes 25% of the maximum health of each unit it aims at (targetFlags 4,
  parameter type 7, magic) and its row 199271 200% of the Flameling's own (targetFlags 1, after 500 ms: it blows
  itself up). So the Flameling casts it once, taking every player in the instance (derived:
  Spell4Effects of 76781; reference: a tester on retail footage, 2026-12-10: 757 + 252 from one at about 4.5k
  health).
  """
  use BezgelorWorld.Script, creature: [67_977, 71_229]

  alias BezgelorWorld.Script.Context

  @detonate 76_781
  @boss [67_944, 71_226]
  # it blows itself up 500 ms after Detonate (its row 199271); the corpse stays for its death to play out (at 800 ms
  # it was gone mid-fall, a tester, 2026-12-10)
  @gone_ms 4_000

  @impl true
  def on_death(_killer, ctx), do: for(id <- @boss, do: {:signal, {:creature_id, id}, :flameling_down, %{guid: ctx.owner}})

  @impl true
  def on_signal(name, data, ctx) when is_binary(name), do: on_signal(String.to_atom(name), data, ctx)

  # (76781 has no telegraph and no area constraints: its 25% of maximum health reaches every player in the instance,
  # with no search round it; before, it reached nobody, a tester, 2026-12-11. Not Wrathbone.)
  def on_signal(:detonate, _data, ctx) do
    case owner(ctx) do
      %{alive?: true} ->
        boss = for id <- @boss, c <- Context.creatures(ctx, id), do: c.guid
        [{:cast, :self, @detonate, :self, all_players: true, spared: boss}, {:timer, :gone, @gone_ms}]

      _ ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end
