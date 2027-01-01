defmodule BezgelorWorld.Scripts.Housing.TowerDefender do
  @moduledoc """
  Tower Defender (challenge 971), the challenge of the Osun Foundry (plug 220): "Use elemental powers
  to kill Osun before they reach the tower's peak", 5 waves in 4:15. Its Book of Elements and TD
  Endpoint stand on the plot by `BezgelorWorld.Housing.PlugChallenges`; this module is the
  Endpoint's script (Creature2 46758, invisible, on the top of the tower), which sends the Osun.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: two recordings, and the
  client tables):

    * examining the Book of Elements (47716) starts it, says "Kill the waves of Osun before they
      reach the top of Osun Foundry tower!" (text 429778) and gives the player four powers (Spell4
      45410, whose bar is ActionBarShortcutSet 427): Orbital Strike (45405) and three towers, Frost
      (45452), Flame (45459) and Lightning (45460), each 21 s where it is put and on one cooldown of
      7.5 s. Their damage is a share of an Osun's health that depends on the Osun (the effects'
      prerequisites name the three);
    * three portals (46760) open, one to the north-west and two to the east, and Osun Acolytes
      (46782), Warhounds (46784) and, from the end of the second wave, Hammerlords (46783) walk from
      them up the foundry's ramps to its top;
    * the waves go by the clock, not by kills: in both recordings the count rose with 3:24, 2:39,
      1:54 and 1:09 left, and the run completed at 0:00;
    * an Osun that reaches the top is gone, with "Warning: the Osun are escaping!" (430284); too many
      fail the run ("Too many Osun have escaped!", 430030). One recorded run completed with three.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): the run fails with the
  `escapes/0`th Osun at the top; the waves' make-up (`waves/0`) and the pace of each Osun
  (`speed/1`), after the recordings; the portals' places (`portals/0`); a run completes
  `survive_lead_ms/0` before its timer runs out, as the timer's end would fail it. The Osun are
  spawned hostile to players (faction 218: the powers hit only what their caster can fight, and to
  players the Osun's own faction 1185 is not), never fight back, and give no loot or experience
  (they are level 50, whoever's residence it is).

  Logs `[TowerDefender]`.
  """
  use BezgelorWorld.Script, creature: [46_758], name: "OsunFoundry"

  require Logger

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 971
  @endpoint 46_758
  @book 47_716
  @portal 46_760
  @acolyte 46_782
  @hammerlord 46_783
  @warhound 46_784
  @powers 45_410
  @hostile 218
  @start_text 429_778
  @escape_text 430_284
  @failed_text 430_030
  @duration_ms 255_000

  # When the count rises, from the start of the run (the recordings: 3:24, 2:39, 1:54 and 1:09 left).
  @steps [51_000, 96_000, 141_000, 186_000]

  # The portals, as offsets from the cell's centre and ground.
  @portals %{
    north_west: {-13.0, 0.2, -17.0},
    east_north: {14.0, 0.2, -5.0},
    east_south: {14.0, 0.2, 7.0}
  }

  # The way up from the foot of the first ramp to the top, along the collision meshes of the cell's
  # walkways: the ramp on the west side, its landing, the ramp east, its landing, the ramp north, and
  # the tower's top.
  @climb [
    {-12.0, 0.1, 3.6},
    {-12.0, 4.5, 11.0},
    {-11.0, 4.5, 12.5},
    {-9.7, 4.5, 12.5},
    {6.2, 13.9, 12.5},
    {9.0, 13.9, 12.0},
    {9.5, 14.0, 11.2},
    {9.5, 24.7, -8.8},
    {9.0, 24.7, -10.5},
    {8.0, 23.5, -12.0},
    {7.0, 23.5, -15.0}
  ]

  # `[{ms from the start, portal, [creature2 id]}]`, each group's Osun `spacing_ms/0` apart. After the
  # recordings: three Acolytes from the north-west first, the east about 25 s later, Hammerlords from
  # 2:48 left. The last wave's groups from 205 s on come as both recordings show them: Acolytes with
  # 0:50 left, Warhounds with 0:41, Hammerlords with 0:35 and a Warhound with 0:26. A guess in the rest.
  @waves [
    {6_500, :north_west, [@acolyte, @acolyte, @acolyte]},
    {31_000, :east_north, [@acolyte, @warhound]},
    {32_000, :east_south, [@warhound, @acolyte]},
    {54_000, :north_west, [@acolyte, @warhound, @acolyte]},
    {70_000, :east_north, [@acolyte, @warhound]},
    {71_000, :east_south, [@acolyte, @warhound]},
    {87_000, :north_west, [@hammerlord]},
    {99_000, :north_west, [@acolyte, @acolyte, @warhound]},
    {114_000, :east_north, [@hammerlord]},
    {115_000, :east_south, [@acolyte, @acolyte]},
    {130_000, :north_west, [@warhound, @warhound, @warhound]},
    {144_000, :north_west, [@hammerlord, @acolyte, @acolyte]},
    {159_000, :east_north, [@warhound, @warhound, @acolyte]},
    {160_000, :east_south, [@warhound, @acolyte, @acolyte]},
    {175_000, :north_west, [@hammerlord, @acolyte]},
    {189_000, :north_west, [@acolyte, @acolyte, @acolyte, @hammerlord]},
    {191_000, :east_north, [@hammerlord, @hammerlord]},
    {205_000, :east_south, [@acolyte, @acolyte, @acolyte, @acolyte]},
    {214_000, :north_west, [@warhound, @warhound]},
    {220_000, :east_north, [@hammerlord, @hammerlord, @hammerlord]},
    {229_000, :north_west, [@warhound]}
  ]

  @doc "Challenge 971."
  def challenge, do: @challenge

  @doc "The TD Endpoint (Creature2 46758), the Book of Elements (47716) and the TD Portal (46760)."
  def endpoint, do: @endpoint
  def book, do: @book
  def portal, do: @portal

  @doc "The Osun: the Acolyte (46782), the Hammerlord (46783) and the Warhound (46784)."
  def osun, do: [@acolyte, @hammerlord, @warhound]

  @doc "Spell4 45410: the aura that shows the bar of the four powers."
  def powers, do: @powers

  @doc "The banner of the start (text 429778)."
  def start_text, do: @start_text

  @doc "When the count rises (ms from the start)."
  def steps, do: @steps

  @doc "The portals: name => offset from the cell's centre and ground."
  def portals, do: @portals

  @doc "The waves' groups: `[{ms, portal, [creature2 id]}]`."
  def waves, do: @waves

  @doc "How far apart the Osun of a group come through their portal (ms)."
  def spacing_ms, do: 1_500

  @doc "The Osun that reach the top and fail the run: the fourth (a guess: a recorded run completed with three)."
  def escapes, do: 4

  @doc """
  How fast an Osun walks (m/s). An Acolyte that got through took about 42 s from its portal; over the
  same ground, from the north-west portal to the first ramp, a recording shows a Warhound go 1.6 times
  and a Hammerlord 1.1 times as fast.
  """
  def speed(@acolyte), do: 2.0
  def speed(@warhound), do: 3.3
  def speed(@hammerlord), do: 2.2

  @doc "How often the foundry looks at its clock and its Osun at their way (ms)."
  def watch_ms, do: 250

  @doc "How long before the timer runs out a run that held completes (ms)."
  def survive_lead_ms, do: 500

  @doc "Every Osun of a run: `[{ms, portal, creature2 id}]` in order."
  def spawns do
    for(
      {at, portal, ids} <- @waves,
      {id, i} <- Enum.with_index(ids),
      do: {at + i * spacing_ms(), portal, id}
    )
    |> Enum.sort()
  end

  @doc "The way of an Osun from `portal` to the top, as offsets: the portal first."
  def way(:north_west), do: [@portals.north_west | @climb]

  def way(east) do
    {x, y, _z} = from = @portals[east]
    # (between the two forges)
    [from, {x - 4.0, y, 1.5} | [{-10.5, 0.1, 2.0} | @climb]]
  end

  @doc "The length of a way (m)."
  def length_of([_ | rest] = way),
    do: way |> Enum.zip(rest) |> Enum.map(fn {a, b} -> Context.distance(a, b) end) |> Enum.sum()

  @doc "What is left of a way after `done` metres: its points still ahead."
  def ahead([_last], _done), do: []

  def ahead([a, b | rest], done) do
    leg = Context.distance(a, b)
    if done >= leg, do: ahead([b | rest], done - leg), else: [b | rest]
  end

  @doc "How many of a run's waves are over `ms` after its start."
  def waves_over(ms), do: Enum.count(@steps, &(&1 <= ms))

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
       {:auto_attack, :self, false}
     ], idle()}
  end

  # runners: player => %{waves: counted, escaped: n}; t0: when the clock of the waves began; left: the
  # Osun still to come.
  defp idle, do: %{runners: %{}, t0: nil, left: []}

  @impl true
  def on_unload(ctx),
    do: clear() ++ for({p, _} <- Context.state(ctx).runners, do: {:remove_aura, p, @powers})

  # The book was examined (`BookOfElements`): the player runs the challenge; the first one opens the
  # portals.
  @impl true
  def on_signal(:book_read, %{player: player, plot: plot}, ctx) do
    s = Context.state(ctx)

    cond do
      plot != plot(ctx) ->
        :ok

      s.t0 == nil ->
        Logger.debug("[TowerDefender] #{player} read the book, plot #{inspect(plot)}")

        {for({name, _} <- @portals, do: open(ctx, name)) ++ [{:timer, :watch, watch_ms()}],
         %{s | runners: %{player => fresh()}, t0: Context.now(ctx), left: spawns()}}

      true ->
        {[], put_in(s.runners[player], fresh())}
    end
  end

  # An Osun reached the top (`Osun`): it is gone, and each run on the plot counts it.
  def on_signal(:escaped, %{unit: unit, plot: plot}, ctx) do
    s = Context.state(ctx)

    if plot == plot(ctx) do
      Logger.debug("[TowerDefender] an Osun escaped on plot #{inspect(plot)}")
      runners = Map.new(s.runners, fn {p, r} -> {p, %{r | escaped: r.escaped + 1}} end)

      told =
        for {p, r} <- runners, a <- told(p, r.escaped), do: a

      {[{:despawn, unit} | told], %{s | runners: runners}}
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    {counted, runners} = count(ctx, s.runners)
    off = for {p, _} <- s.runners, not Map.has_key?(runners, p), do: {:remove_aura, p, @powers}
    s = %{s | runners: runners}

    if map_size(runners) == 0 do
      Logger.debug("[TowerDefender] the portals close on plot #{inspect(plot(ctx))}")
      {off ++ clear(), idle()}
    else
      {come, s} = send_osun(ctx, s)
      {off ++ counted ++ come ++ [{:timer, :watch, watch_ms()}], s}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp told(player, escaped) do
    if escaped >= escapes(),
      do: [banner(player, @failed_text), {:challenge, player, :fail, @challenge}],
      else: [banner(player, @escape_text)]
  end

  defp banner(player, text), do: {:packet, player, ServerStoryPanelCustomShow.new(:urgent, text)}

  defp fresh, do: %{waves: 0, escaped: 0}

  # The waves each run has held since the last look, by its own clock; the runs that ended are left out.
  defp count(ctx, runners) do
    Enum.reduce(runners, {[], %{}}, fn {p, r}, {actions, kept} ->
      case Context.challenge(ctx, p, @challenge) do
        nil ->
          {actions, kept}

        %{ends_at: ends_at} ->
          left = ends_at - System.system_time(:millisecond)

          over =
            if left <= survive_lead_ms(),
              do: length(@steps) + 1,
              else: waves_over(@duration_ms - left)

          step =
            if over > r.waves,
              do: [{:challenge, p, {:advance, over - r.waves}, @challenge}],
              else: []

          {actions ++ step, Map.put(kept, p, %{r | waves: max(over, r.waves)})}
      end
    end)
  end

  # The Osun that are due. A run that began later than the first goes on after the last wave: the waves
  # come round again.
  defp send_osun(ctx, s) do
    now = Context.now(ctx)

    s = if now - s.t0 >= @duration_ms, do: %{s | t0: s.t0 + @duration_ms, left: spawns()}, else: s
    {due, left} = Enum.split_while(s.left, fn {at, _, _} -> at <= now - s.t0 end)
    {Enum.flat_map(due, &osun(ctx, &1)), %{s | left: left}}
  end

  defp osun(ctx, {_at, portal, id}) do
    data = Map.merge(Context.spawn_data(ctx) || %{}, %{portal: portal})

    [
      {:spawn, id, PlugChallenges.place(@portals[portal], area(ctx)),
       keep_height: true, tag: :osun, faction: @hostile, level: 50, script_data: data}
    ]
  end

  defp open(ctx, name) do
    {x, _, z} = @portals[name]
    [_, {tx, _, tz} | _] = way(name)

    {:spawn, @portal, PlugChallenges.place(@portals[name], area(ctx)),
     keep_height: true, tag: :portal, yaw: :math.atan2(-(tx - x), -(tz - z))}
  end

  defp clear, do: [{:despawn, {:spawned, :osun}}, {:despawn, {:spawned, :portal}}]

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]

  @doc false
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.Osun do
  @moduledoc """
  An Osun of Tower Defender (`BezgelorWorld.Scripts.Housing.TowerDefender`): it walks from its portal
  to the top of the foundry, whatever hits it, slower while a Snare is on it (the Frost Tower's), and
  tells the foundry when it is there.
  """
  use BezgelorWorld.Script, creature: [46_782, 46_783, 46_784], name: "FoundryOsun"

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.TowerDefender

  @impl true
  def on_load(ctx) do
    case Context.spawn_data(ctx) do
      %{portal: portal} ->
        {[
           {:set_flags, :self,
            %{passive: true, never_fights: true, no_loot: true, no_experience: true}},
           {:auto_attack, :self, false},
           {:timer, :walk, 0}
         ], %{portal: portal, done: 0.0, pace: 0.0, at: Context.now(ctx)}}

      _ ->
        {[], nil}
    end
  end

  @impl true
  def on_timer(:walk, _data, ctx) do
    %{portal: portal} = s = Context.state(ctx)
    now = Context.now(ctx)
    way = TowerDefender.way(portal)
    done = s.done + s.pace * (now - s.at) / 1000
    pace = pace(ctx)

    cond do
      not match?(%{alive?: true}, Context.owner(ctx)) ->
        :ok

      done >= TowerDefender.length_of(way) ->
        [
          {:signal, {:creature_id, TowerDefender.endpoint()}, :escaped,
           %{unit: Context.owner(ctx).guid, plot: TowerDefender.plot(ctx)}}
        ]

      true ->
        walk =
          if pace == s.pace,
            do: [],
            else: [{:move_path, :self, points(ctx, TowerDefender.ahead(way, done)), pace}]

        {walk ++ [{:timer, :walk, TowerDefender.watch_ms()}],
         %{s | done: done, pace: pace, at: now}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp pace(ctx) do
    %{guid: guid, creature_id: id} = Context.owner(ctx)
    TowerDefender.speed(id) * (1.0 - Context.snare(ctx, guid))
  end

  defp points(ctx, offsets) do
    %{area: area} = Context.spawn_data(ctx)
    Enum.map(offsets, &PlugChallenges.place(&1, area))
  end
end

defmodule BezgelorWorld.Scripts.Housing.BookOfElements do
  @moduledoc """
  The Osun Foundry's Book of Elements (Creature2 47716): examining it starts Tower Defender, gives the
  player its four powers (Spell4 45410, with their bar) and shows the start's banner; the foundry
  (`BezgelorWorld.Scripts.Housing.TowerDefender`) opens its portals.
  """
  use BezgelorWorld.Script, creature: [47_716], name: "BookOfElements"

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.TowerDefender

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    if Context.challenge(ctx, player, TowerDefender.challenge()) == nil,
      do: [
        {:challenge, player, :start, TowerDefender.challenge()},
        {:timer, {:read, player}, 0}
      ],
      else: [{:apply_aura, player, TowerDefender.powers()}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Started without this unit (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: id}, _ctx),
    do: if(id == TowerDefender.challenge(), do: [{:timer, {:read, player}, 0}], else: :ok)

  def on_signal(_name, _data, _ctx), do: :ok

  # Started (not on cooldown, on its plot): the powers, the banner, and the foundry hears of it.
  @impl true
  def on_timer({:read, player}, _data, ctx) do
    if Context.challenge(ctx, player, TowerDefender.challenge()) != nil,
      do: [
        {:apply_aura, player, TowerDefender.powers()},
        {:packet, player, ServerStoryPanelCustomShow.new(:urgent, TowerDefender.start_text())},
        {:signal, {:creature_id, TowerDefender.endpoint()}, :book_read,
         %{player: player, plot: TowerDefender.plot(ctx)}}
      ],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
