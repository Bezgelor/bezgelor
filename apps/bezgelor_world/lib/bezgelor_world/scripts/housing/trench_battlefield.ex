defmodule BezgelorWorld.Scripts.Housing.TrenchBattlefield do
  @moduledoc """
  Trench Battlefield, the challenge of the two plugs of that name: 746 of the Dominion's (plug 365), 978
  of the Exiles' (371). "Defend the trench": 15 invaders killed. The Start Control (Creature2 42357 and
  47122) and the three Turrets stand on the plot by `BezgelorWorld.Housing.PlugChallenges`; this module
  is the Control's script, which runs the assault.

  What the client says (docs/research/2026-12-19-housing-plug-challenges.md; no recording was found):

    * the target group 5597: a Trench Yeti (42335, 47121) or an Explosive Mammodin (42385), level 41 to 61;
    * the Control is used for 1 s from 5 m, a Turret (46530, 47124) for 3 s from 5 m, an Explosive (46421,
      47123) from 4 m by the client's rapid-tap window (ClientSideInteraction 856, 10 s); a turret's shot is
      Blast (Spell4 42807, 1 s, 30 m); an invader leaves with Teleport Out (45792);
    * the lines (`text/1`): the start asks the player to activate the turrets and keep the trench from being
      overrun; others say that all turrets are down, that all are active, that the trench is about to be
      overrun, that an explosive was placed or disarmed, and that the trench was overrun.

  Everything else is **designed**, a guess after those lines (docs/design/designed-values.md, "Housing
  plug challenges"): an invader every `invader_ms/0`, at most `max_invaders/0` at once, two yetis to a
  mammodin, at the player's level held within 41 to 61, walking from the open ground in the north to a
  turret and on into the trench (`way/3`); a yeti that has struck an active turret `smashes/0` times,
  or a mammodin that blows up beside it, knocks it out; an active turret takes `shot_share/0` of an invader's health every `shot_ms/0`;
  an explosive every `explosive_ms/0`, on one of the two places where the cell draws one, which counts as
  an invader through unless it is disarmed within `fuse_ms/0`; the `passes/0`th invader through fails the
  run. An invader killed by a turret counts as one killed by the player; each counts one.

  The turrets are the ones the cell draws. They are props, which the client neither turns nor animates, also
  when a unit is bound to them, so the Turret units a player uses are invisible, on their tops, and the shot
  comes from an invisible unit at the prop's muzzle (`muzzles/1`): Blast's beam and hit, and as it goes off
  the red muzzle flash of another turret's shot (`flash/0`), as Blast's own flashes follow the animation of a
  gun that is a unit. An active turret shoots only at invaders in front of it (`arc/0`), and offers no use
  (`ServerUnitInUse`) until it is knocked out.

  Logs `[Trench]`.
  """
  use BezgelorWorld.Script, creature: [42_357, 47_122], name: "TrenchControl"

  require Logger

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerUnitInUse}
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Eggbeater

  @blast 42_807
  @flash 39_564
  @muzzle 48_285
  @mammodin 42_385
  @group 5597

  @sides %{
    42_357 => %{
      challenge: 746,
      yeti: 42_335,
      turret: 46_530,
      explosive: 46_421,
      # Where a player uses each: on top of the cell's turret props.
      turrets: %{1 => {-7.7, 2.39, 1.85}, 2 => {11.7, 2.78, 11.9}, 3 => {3.0, 3.44, 10.8}},
      # The muzzles of those props, and the yaw they look along.
      muzzles: %{
        1 => {{-7.93, 3.61, 0.54}, -0.4},
        2 => {{10.99, 4.07, 11.06}, 0.294},
        3 => {{2.16, 4.92, 9.26}, 0.028}
      },
      # The cell's explosives (PRP_Bomb_C4Dynomite_000), which the unit's model covers: `{offset, yaw}`.
      explosives: [{{-2.89, -1.01, 15.08}, 2.34}, {{-5.97, 2.74, 25.11}, 2.677}],
      # Turret => the way to it, and on from it into the trench.
      ways: %{
        1 =>
          {[{-8.0, 0.2, -27.0}, {-9.5, 0.2, -13.0}, {-7.5, 0.85, -1.5}],
           [
             {-9.5, 1.2, 1.0},
             {-11.5, 1.1, 7.0},
             {-12.5, 1.2, 8.0},
             {-11.5, 0.5, 10.5},
             {-9.0, -0.95, 13.0}
           ]},
        2 =>
          {[
             {8.0, 0.25, -27.0},
             {9.5, -1.2, -20.0},
             {9.5, -0.1, -0.5},
             {10.0, 0.95, 6.5},
             {11.5, 1.75, 8.5}
           ],
           [
             {14.5, 2.9, 12.0},
             {14.5, 2.2, 15.0},
             {14.5, 2.45, 21.0},
             {14.0, 1.25, 25.0},
             {12.5, 0.2, 26.5},
             {10.0, -0.7, 25.0}
           ]},
        3 =>
          {[
             {0.0, 0.25, -28.0},
             {0.0, -1.05, -21.0},
             {-1.0, -0.6, -6.0},
             {-1.0, 0.85, 4.5},
             {-0.5, 2.0, 8.5},
             {0.5, 2.2, 9.5}
           ],
           [
             {-4.5, 1.9, 6.0},
             {-11.0, 1.2, 6.5},
             {-12.5, 1.2, 8.0},
             {-11.5, 0.5, 10.5},
             {-9.0, -0.95, 13.0}
           ]}
      }
    },
    47_122 => %{
      challenge: 978,
      yeti: 47_121,
      turret: 47_124,
      explosive: 47_123,
      turrets: %{1 => {-7.4, 3.03, 1.6}, 2 => {11.5, 3.54, 13.35}, 3 => {3.0, 4.45, 10.4}},
      muzzles: %{
        1 => {{-7.13, 3.04, -0.05}, -0.252},
        2 => {{11.02, 3.07, 11.79}, 0.271},
        3 => {{3.08, 4.87, 8.61}, -0.036}
      },
      explosives: [{{-2.07, -1.63, 16.48}, 2.532}, {{-5.88, 1.7, 26.0}, 2.653}],
      ways: %{
        1 =>
          {[{-8.0, -0.25, -27.0}, {-8.0, 0.0, -2.5}, {-7.5, 0.05, -1.5}],
           [
             {-10.5, 0.2, 0.0},
             {-10.5, 1.5, 4.0},
             {-13.0, 1.85, 7.5},
             {-12.5, -2.65, 10.5},
             {-9.0, -1.6, 13.0}
           ]},
        2 =>
          {[{8.0, -0.1, -27.0}, {9.0, 0.2, 1.0}, {10.0, 1.3, 8.5}, {11.5, 1.05, 10.0}],
           [
             {13.0, 1.75, 13.5},
             {14.0, 1.95, 17.0},
             {15.0, 1.6, 19.0},
             {14.5, 1.8, 24.0},
             {13.0, 0.0, 25.0},
             {10.0, -1.75, 25.0}
           ]},
        3 =>
          {[
             {0.0, -0.25, -28.0},
             {-2.5, 0.4, 1.0},
             {-4.0, 1.45, 5.0},
             {-3.0, 1.8, 7.5},
             {-1.0, 1.55, 9.5},
             {0.5, 1.7, 9.5}
           ],
           [
             {-1.0, 1.55, 9.5},
             {-3.5, 1.6, 6.5},
             {-4.5, 1.55, 4.5},
             {-10.5, 1.4, 4.5},
             {-13.0, 1.85, 7.5},
             {-12.5, -2.65, 10.5},
             {-9.0, -1.6, 13.0}
           ]}
      }
    }
  }

  @texts %{
    start: 437_548,
    turrets_down: 437_543,
    turrets_up: 437_590,
    nearly_overrun: 437_570,
    explosive_placed: 437_578,
    explosive_disarmed: 437_727,
    overrun: 437_581
  }

  @doc "The Start Controls: the Dominion plug's (42357) and the Exile one's (47122)."
  def controls, do: [42_357, 47_122]

  @doc "The challenge a Control starts: 746 or 978."
  def challenge(control), do: @sides[control].challenge

  @doc "The challenges' target group (5597): the yetis and the mammodin."
  def group, do: @group

  @doc "A Control's Trench Yeti, Turret and Explosive (Creature2 ids)."
  def yeti(control), do: @sides[control].yeti
  def turret(control), do: @sides[control].turret
  def explosive(control), do: @sides[control].explosive

  @doc "The Explosive Mammodin (Creature2 42385), of both plugs."
  def mammodin, do: @mammodin

  @doc "The invaders of a Control's challenge."
  def invaders(control), do: [yeti(control), @mammodin]

  @doc "The turrets of a Control's plot: `%{number => offset}` from the cell's centre and ground."
  def turrets(control), do: @sides[control].turrets

  @doc "The muzzle of each turret, and the yaw it looks along: `%{number => {offset, yaw}}`."
  def muzzles(control), do: @sides[control].muzzles

  @doc "Creature2 48285, Invisible Spawn Point: what shoots, at a turret's muzzle."
  def muzzle, do: @muzzle

  @doc "Where an explosive is placed: `[{offset, yaw}]`."
  def explosives(control), do: @sides[control].explosives

  @doc "An invader's way past turret `n`: `:turret` to it, `:trench` on into the trench."
  def way(control, n, :turret), do: @sides[control].ways[n] |> elem(0)
  def way(control, n, :trench), do: @sides[control].ways[n] |> elem(1)

  @doc "A banner's text id."
  def text(name), do: Map.fetch!(@texts, name)

  @doc "Spell4 42807, a turret's shot."
  def blast, do: @blast

  @doc "How long between two invaders (ms), and before the first (guesses)."
  def invader_ms, do: 12_000
  def first_invader_ms, do: 4_000

  @doc "How many invaders are on the plot at once at most (a guess)."
  def max_invaders, do: 4

  @doc "The invaders' level range (their Creature2 rows)."
  def levels, do: 41..61

  @doc "The invader through the trench that fails the run, and the one that brings the warning (guesses)."
  def passes, do: 5
  def warning, do: 3

  @doc "How often an active turret shoots (ms), and the share of an invader's health a shot takes (guesses)."
  def shot_ms, do: 4_000
  def shot_share, do: 0.06

  @doc "Spell4 39564, the auto-attack of another turret: its muzzle flash (a guess)."
  def flash, do: @flash

  @doc "How far to either side of the way it looks a turret shoots (radians; a guess)."
  def arc, do: 1.3

  @doc "A shot's range (m) and cast (ms): Blast's Spell4 row."
  def shot_range, do: 30.0
  def shot_cast_ms, do: 1_000

  @doc "How many times a yeti strikes an active turret before it is out, and how often (ms; guesses)."
  def smashes, do: 3
  def smash_ms, do: 2_000

  @doc "How long between two explosives, and before the first (ms), and how long one takes to blow (guesses)."
  def explosive_ms, do: 45_000
  def fuse_ms, do: 20_000

  @doc "How often the Control looks at its plot (ms)."
  def watch_ms, do: 500

  @doc "The `n`th invader of a run (from 0): two yetis to a mammodin."
  def invader(control, n), do: if(rem(n, 3) == 2, do: @mammodin, else: yeti(control))

  @doc """
  The turret the `n`th invader goes for: each in turn, but a mammodin one that is active when it comes
  (`up`), if there is any.
  """
  def goal(@mammodin, _n, [_ | _] = up), do: Enum.random(up)
  def goal(_id, n, _up), do: rem(n, 3) + 1

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:auto_attack, :self, false},
       {:timer, :watch, 0}
     ], nil}
  end

  @impl true
  def on_unload(_ctx),
    do: [
      {:despawn, {:spawned, :invader}},
      {:despawn, {:spawned, :explosive}}
    ]

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    if Context.challenge(ctx, player, challenge(own_id(ctx))) == nil,
      do: [
        {:challenge, player, :start, challenge(own_id(ctx))},
        {:timer, {:started, player}, 0}
      ],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    runners = runners(ctx)
    {actions, run} = assault(ctx, Context.state(ctx), runners)
    run = if run, do: Map.put(run, :runners, Enum.map(runners, & &1.guid))
    {actions ++ [{:timer, :watch, watch_ms()}], run}
  end

  # Started (not on cooldown, on its plot).
  def on_timer({:started, player}, _data, ctx) do
    if Context.challenge(ctx, player, challenge(own_id(ctx))) != nil,
      do: [banner(player, :start)],
      else: :ok
  end

  # A turret's shot goes off and lands. An invader that fights a player goes on with that fight.
  def on_timer({:hit, muzzle}, unit, ctx) do
    case Context.creature(ctx, unit) do
      %{alive?: true, max_health: max, in_combat?: fights?, target: target} ->
        flash = [{:cast, muzzle, @flash, unit, visual_only: true, visual_target: true}]

        if not fights? or is_integer(target),
          do:
            flash ++
              [{:hurt, unit, max(round(max * shot_share()), 1), if(fights?, do: target)}],
          else: flash

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_signal(name, %{plot: plot} = data, ctx) do
    run = Context.state(ctx)

    if run != nil and plot == plot(ctx),
      do: heard(name, data, ctx, run),
      else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # A player activated a turret.
  defp heard(:turret_used, %{turret: n}, ctx, run) do
    if n in run.up do
      :ok
    else
      up = [n | run.up]
      Logger.debug("[Trench] turret #{n} is up on plot #{inspect(plot(ctx))}")

      all =
        if length(up) == map_size(turrets(own_id(ctx))), do: banners(ctx, :turrets_up), else: []

      {in_use(ctx, n, true) ++ all, %{run | up: up, shots: Map.delete(run.shots, n)}}
    end
  end

  # An invader stands at its turret. A mammodin blows up beside an active one; a yeti strikes it until it is out.
  defp heard(:arrived, %{unit: unit, turret: n, mammodin?: true}, _ctx, run),
    do: [{:signal, {:creature, unit}, if(n in run.up, do: :blow_up, else: :go_on), %{}}]

  defp heard(:arrived, %{unit: unit, turret: n}, ctx, run) do
    case if(n in run.up, do: turret_unit(ctx, n)) do
      nil -> [{:signal, {:creature, unit}, :go_on, %{}}]
      turret -> [{:signal, {:creature, unit}, :smash, %{turret: turret.guid}}]
    end
  end

  defp heard(:smashed, %{unit: unit, turret: n}, ctx, run) do
    {actions, run} = knock_out(ctx, run, n)
    {actions ++ [{:signal, {:creature, unit}, :go_on, %{}}], run}
  end

  defp heard(:blown_up, %{turret: n}, ctx, run), do: knock_out(ctx, run, n)
  defp heard(:passed, _data, ctx, run), do: through(ctx, run)

  defp heard(:killed, _data, ctx, _run),
    do: for(p <- runners(ctx), do: {:challenge, p.guid, {:advance, 1}, challenge(own_id(ctx))})

  defp heard(:disarmed, _data, ctx, %{fuse: fuse} = run) when fuse != nil,
    do:
      {[{:despawn, {:spawned, :explosive}} | banners(ctx, :explosive_disarmed)],
       %{run | fuse: nil}}

  defp heard(_name, _data, _ctx, _run), do: :ok

  # -- the assault ----------------------------------------------------------------------

  # The state: nil with nobody running, else `up` the active turrets, `sent` and `passed` the invaders so far,
  # `next` when the next comes, `shots` when each turret shoots again `placed` the explosives so far,
  # `explosive` when the next is placed and `fuse` when the one that lies there blows.
  defp assault(_ctx, nil, []), do: {[], nil}

  defp assault(ctx, run, []) do
    Logger.debug("[Trench] the assault ends on plot #{inspect(plot(ctx))}")
    free = Enum.flat_map(run.up, &in_use(ctx, &1, false))

    {[
       {:despawn, {:alive, {:spawned, :invader}}},
       {:despawn, {:spawned, :explosive}} | free
     ], nil}
  end

  defp assault(ctx, nil, _runners) do
    now = Context.now(ctx)

    {[],
     %{
       up: [],
       sent: 0,
       passed: 0,
       next: now + first_invader_ms(),
       shots: %{},
       placed: 0,
       explosive: now + explosive_ms(),
       fuse: nil
     }}
  end

  defp assault(ctx, run, runners) do
    now = Context.now(ctx)
    {come, run} = send_invader(ctx, run, runners, now)
    {shots, run} = shoot(ctx, run, now)
    {explosives, run} = explosives(ctx, run, now)
    {come ++ shots ++ explosives, run}
  end

  defp send_invader(ctx, run, runners, now) do
    if now >= run.next and length(alive(ctx)) < max_invaders() do
      control = own_id(ctx)
      id = invader(control, run.sent)
      n = goal(id, run.sent, run.up)
      level = Enum.random(runners).level

      data =
        Map.merge(Context.spawn_data(ctx) || %{}, %{
          control: control,
          turret: n,
          # Weaker players meet invaders above their level, which the turrets kill for them.
          no_experience?: is_integer(level) and level < levels().first
        })

      {[
         {:spawn, id, PlugChallenges.place(hd(way(control, n, :turret)), area(ctx)),
          keep_height: true,
          tag: :invader,
          level: Eggbeater.level_in(level, levels()),
          yaw: :math.pi(),
          script_data: data}
       ], %{run | sent: run.sent + 1, next: now + invader_ms()}}
    else
      {[], run}
    end
  end

  # Each active turret that is ready shoots at the invader nearest to it among those in front of it.
  defp shoot(ctx, run, now) do
    invaders = alive(ctx)

    Enum.reduce(run.up, {[], run}, fn n, {actions, run} ->
      {offset, yaw} = muzzles(own_id(ctx))[n]
      at = PlugChallenges.place(offset, area(ctx))

      with true <- now >= Map.get(run.shots, n, now),
           %{guid: muzzle} <- unit_at(ctx, muzzle(), offset),
           [target | _] <-
             invaders
             |> Enum.filter(&(Context.distance(&1.position, at) <= shot_range()))
             |> Enum.filter(&(abs(turned(Telegraph.angle_to(at, &1.position), yaw)) <= arc()))
             |> Enum.sort_by(&Context.distance(&1.position, at)) do
        {actions ++
           [
             {:cast, muzzle, @blast, target.guid, visual_only: true, visual_target: true},
             {:timer, {:hit, muzzle}, shot_cast_ms(), target.guid}
           ], %{run | shots: Map.put(run.shots, n, now + shot_ms())}}
      else
        _ -> {actions, run}
      end
    end)
  end

  # From one yaw to another, the shorter way round.
  defp turned(to, from), do: :math.atan2(:math.sin(to - from), :math.cos(to - from))

  defp in_use(ctx, n, in_use) do
    case turret_unit(ctx, n) do
      nil -> []
      unit -> [{:packet, :players, %ServerUnitInUse{unit_id: unit.guid, in_use: in_use}}]
    end
  end

  defp turret_unit(ctx, n), do: unit_at(ctx, turret(own_id(ctx)), turrets(own_id(ctx))[n])

  defp unit_at(ctx, creature_id, offset) do
    at = PlugChallenges.place(offset, area(ctx))

    ctx
    |> Context.creatures(creature_id)
    |> Enum.find(&(Context.distance(&1.position, at) < 0.3))
  end

  # An explosive lies there: it blows when its time is up. Else the next is placed when it is due.
  defp explosives(ctx, %{fuse: fuse} = run, now) when fuse != nil do
    if now < fuse do
      {[], run}
    else
      {actions, run} = through(ctx, %{run | fuse: nil})

      {[{:despawn, {:spawned, :explosive}} | actions], run}
    end
  end

  defp explosives(ctx, %{explosive: due} = run, now) when now >= due do
    control = own_id(ctx)
    places = explosives(control)
    {offset, yaw} = Enum.at(places, rem(run.placed, length(places)))

    {[
       {:spawn, explosive(control), PlugChallenges.place(offset, area(ctx)),
        keep_height: true,
        yaw: yaw,
        tag: :explosive,
        script_data: Map.put(Context.spawn_data(ctx) || %{}, :control, control)}
       | banners(ctx, :explosive_placed)
     ], %{run | placed: run.placed + 1, explosive: now + explosive_ms(), fuse: now + fuse_ms()}}
  end

  defp explosives(_ctx, run, _now), do: {[], run}

  defp knock_out(ctx, run, n) do
    if n in run.up do
      Logger.debug("[Trench] turret #{n} is down on plot #{inspect(plot(ctx))}")
      up = List.delete(run.up, n)
      down = if up == [], do: banners(ctx, :turrets_down), else: []
      {in_use(ctx, n, false) ++ down, %{run | up: up}}
    else
      {[], run}
    end
  end

  defp through(ctx, run) do
    passed = run.passed + 1
    Logger.debug("[Trench] #{passed} through on plot #{inspect(plot(ctx))}")

    actions =
      cond do
        passed >= passes() ->
          banners(ctx, :overrun) ++
            for(p <- runners(ctx), do: {:challenge, p.guid, :fail, challenge(own_id(ctx))})

        passed == warning() ->
          banners(ctx, :nearly_overrun)

        true ->
          []
      end

    {actions, %{run | passed: passed}}
  end

  defp alive(ctx) do
    for guid <- Context.spawned(ctx, :invader),
        c = Context.creature(ctx, guid),
        c != nil and c.alive?,
        do: c
  end

  # Who runs the challenge here. One who steps off the plot is still in it for as long as the challenge gives them to
  # come back.
  defp runners(ctx) do
    id = challenge(own_id(ctx))
    known = (Context.state(ctx) || %{})[:runners] || []

    for p <- Context.players(ctx),
        p.guid in known or PlugChallenges.inside?(area(ctx), p.position),
        Context.challenge(ctx, p.guid, id) != nil,
        do: p
  end

  defp banners(ctx, name), do: for(p <- runners(ctx), do: banner(p.guid, name))

  defp banner(player, name),
    do: {:packet, player, ServerStoryPanelCustomShow.new(:urgent, text(name))}

  defp own_id(ctx), do: Context.owner(ctx).creature_id
  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]
  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.TrenchInvader do
  @moduledoc """
  An invader of Trench Battlefield (`BezgelorWorld.Scripts.Housing.TrenchBattlefield`): a Trench Yeti
  (Creature2 42335, 47121) or an Explosive Mammodin (42385). It walks to its turret and on into the trench,
  where it is through and leaves with Teleport Out. A yeti a player hits turns on that player, and starts
  its way again once the fight is over. At an active turret it stops and strikes it (Spell4 47143, Maul, its
  visuals alone) until the turret is out, so that a player can still save it. A mammodin goes on whatever
  hits it, and blows up beside an active turret (Spell4 53035, its cast and explosion).
  """
  use BezgelorWorld.Script, creature: [42_335, 47_121, 42_385], name: "TrenchInvader"

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.TrenchBattlefield

  @detonation 53_035
  @teleport_out 45_792
  @maul 47_143

  @doc "Spell4 53035, Mammodin Detonation, and its cast (ms)."
  def detonation, do: @detonation
  def detonation_ms, do: 3_500

  @doc "Spell4 47143, Maul: how a yeti strikes a turret."
  def maul, do: @maul

  @doc "Spell4 45792, Teleport Out, and how long after it the invader is gone (ms; the spell's own 1.5 s)."
  def teleport_out, do: @teleport_out
  def leave_ms, do: 1_500

  @doc "How fast an invader walks (m/s; a guess)."
  def speed, do: 1.8

  @doc "How near a point of its way an invader has reached it (m)."
  def reach, do: 0.8

  @doc "How often an invader looks at its way (ms)."
  def watch_ms, do: 250

  @doc "What is left of a way `left` from `position`: without the points already reached."
  def ahead([{x, _, z} | rest] = left, {px, _, pz}) do
    if :math.sqrt((x - px) * (x - px) + (z - pz) * (z - pz)) <= reach(),
      do: ahead(rest, {px, 0.0, pz}),
      else: left
  end

  def ahead([], _position), do: []

  @impl true
  def on_load(ctx) do
    case Context.spawn_data(ctx) do
      %{control: _, turret: _} = data ->
        {[
           {:set_flags, :self,
            %{passive: true, never_fights: true, no_experience: data.no_experience?}},
           {:timer, :walk, 0}
         ], fresh(ctx)}

      _ ->
        {[], nil}
    end
  end

  # `leg`: `:turret` on the way to it, `:asked` standing there, `:smash` striking it (`smash`: the turret's
  # unit, the strikes so far and when the next is due), `:trench` on into the trench, `:over` done;
  # `left`: the points of the leg still ahead; `walking?`: sent on its way; `fights?`: a player drew it off.
  defp fresh(ctx),
    do: %{leg: :turret, left: points(ctx, :turret), walking?: false, fights?: false}

  defp points(ctx, leg) do
    %{control: control, turret: n, area: area} = Context.spawn_data(ctx)
    Enum.map(TrenchBattlefield.way(control, n, leg), &PlugChallenges.place(&1, area))
  end

  # A player's hit turns a yeti on them.
  @impl true
  def on_damaged(attacker, _amount, ctx) do
    s = Context.state(ctx)

    if s != nil and s.leg != :over and not mammodin?(ctx) and Context.player(ctx, attacker) != nil and
         not Context.owner(ctx).in_combat?,
       do:
         {[
            {:stop, :self},
            {:set_flags, :self, %{never_fights: false}},
            {:engage, :self, attacker}
          ], %{s | walking?: false, fights?: true}},
       else: :ok
  end

  @impl true
  def on_death(_killer, ctx) do
    case Context.state(ctx) do
      %{leg: leg} when leg != :over -> [tell(ctx, :killed)]
      _ -> :ok
    end
  end

  @impl true
  def on_timer(:walk, _data, ctx) do
    s = Context.state(ctx)
    owner = Context.owner(ctx)

    cond do
      not match?(%{alive?: true}, owner) or s.leg not in [:turret, :smash, :trench] ->
        :ok

      # In a fight, or on its way back from one.
      owner.ai_state in [:combat, :evade] ->
        [{:timer, :walk, watch_ms()}]

      # The fight is over: it is back where it came in, and sets out again.
      s.fights? ->
        {[{:set_flags, :self, %{never_fights: true}}, {:timer, :walk, 0}], fresh(ctx)}

      s.leg == :smash ->
        smash(s, ctx)

      true ->
        walk(s, owner.position, ctx)
    end
  end

  def on_timer(:blast, _data, ctx),
    do: {[tell(ctx, :blown_up), {:despawn, :self}], %{Context.state(ctx) | leg: :over}}

  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok

  # The Control's answer at the turret.
  @impl true
  def on_signal(:go_on, _data, ctx) do
    case Context.state(ctx) do
      %{leg: :asked} = s ->
        {[{:timer, :walk, 0}], %{s | leg: :trench, left: points(ctx, :trench), walking?: false}}

      _ ->
        :ok
    end
  end

  def on_signal(:smash, %{turret: turret}, ctx) do
    case Context.state(ctx) do
      %{leg: :asked} = s ->
        {[{:timer, :walk, 0}],
         Map.merge(s, %{leg: :smash, smash: %{turret: turret, done: 0, next: Context.now(ctx)}})}

      _ ->
        :ok
    end
  end

  def on_signal(:blow_up, _data, ctx) do
    if match?(%{leg: :asked}, Context.state(ctx)),
      do: [{:cast, :self, @detonation, :self}, {:timer, :blast, detonation_ms()}],
      else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp walk(s, position, ctx) do
    case ahead(s.left, position) do
      [] ->
        arrived(ctx, s)

      left ->
        walk = if s.walking?, do: [], else: [{:move_path, :self, left, speed()}]
        {walk ++ [{:timer, :walk, watch_ms()}], %{s | left: left, walking?: true}}
    end
  end

  defp smash(%{smash: smash} = s, ctx) do
    now = Context.now(ctx)

    cond do
      now < smash.next ->
        [{:timer, :walk, watch_ms()}]

      smash.done >= TrenchBattlefield.smashes() ->
        {[tell(ctx, :smashed)], %{s | leg: :asked}}

      true ->
        next = now + TrenchBattlefield.smash_ms()

        {[
           {:cast, :self, @maul, smash.turret, visual_only: true, visual_target: true},
           {:timer, :walk, watch_ms()}
         ], %{s | smash: %{smash | done: smash.done + 1, next: next}}}
    end
  end

  defp arrived(ctx, %{leg: :turret} = s), do: {[tell(ctx, :arrived)], %{s | leg: :asked}}

  defp arrived(ctx, %{leg: :trench} = s) do
    {[
       {:set_flags, :self, %{invulnerable: true, untargetable: true}},
       {:cast, :self, @teleport_out, :self},
       {:timer, :gone, leave_ms()},
       tell(ctx, :passed)
     ], %{s | leg: :over}}
  end

  defp tell(ctx, name) do
    %{control: control, turret: n, plot: plot} = Context.spawn_data(ctx)

    {:signal, {:creature_id, control}, name,
     %{unit: Context.owner(ctx).guid, turret: n, plot: plot, mammodin?: mammodin?(ctx)}}
  end

  defp mammodin?(ctx), do: Context.owner(ctx).creature_id == TrenchBattlefield.mammodin()
end

defmodule BezgelorWorld.Scripts.Housing.TrenchTurret do
  @moduledoc """
  A Turret of Trench Battlefield (Creature2 46530, 47124): a player who activates it brings it up, which the
  Control (`BezgelorWorld.Scripts.Housing.TrenchBattlefield`) hears; the Control has it turn and shoot.
  """
  use BezgelorWorld.Script, creature: [46_530, 47_124], name: "TrenchTurret"

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.TrenchBattlefield

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self,
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_activate(_player, _unit, kind, ctx) when kind in [:plain, :activate] do
    %{creature_id: id, position: at} = Context.owner(ctx)
    control = Enum.find(TrenchBattlefield.controls(), &(TrenchBattlefield.turret(&1) == id))

    with %{area: area, plot: plot} <- Context.spawn_data(ctx) do
      {n, _} =
        Enum.min_by(TrenchBattlefield.turrets(control), fn {_, offset} ->
          Context.distance(PlugChallenges.place(offset, area), at)
        end)

      [{:signal, {:creature_id, control}, :turret_used, %{turret: n, plot: plot}}]
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.TrenchExplosive do
  @moduledoc """
  An Explosive of Trench Battlefield (Creature2 46421, 47123): a player who wins its rapid-tap window (Spell4
  45242) disarms it, which the Control (`BezgelorWorld.Scripts.Housing.TrenchBattlefield`) hears.
  """
  use BezgelorWorld.Script, creature: [46_421, 47_123], name: "TrenchExplosive"

  alias BezgelorWorld.Script.Context

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_activate(_player, _unit, kind, ctx) when kind in [:plain, :activate] do
    case Context.spawn_data(ctx) do
      %{control: control, plot: plot} ->
        [{:signal, {:creature_id, control}, :disarmed, %{plot: plot}}]

      _ ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
