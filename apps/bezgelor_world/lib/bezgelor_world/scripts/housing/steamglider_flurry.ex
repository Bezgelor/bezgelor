defmodule BezgelorWorld.Scripts.Housing.SteamgliderFlurry do
  @moduledoc """
  Steamglider Flurry (challenge 989), the challenge of the Anti-Air Defense Tower (plug 193): "Use the
  Rocket Launcher to blast Steamgliders out of the sky", 30 in 3:00. The tower's Rocket Launchers,
  Teleporter and Teleport Destination stand on the plot by `BezgelorWorld.Housing.PlugChallenges`;
  this module is the Teleporter's script (Creature2 49790), which takes players up the tower and
  keeps the Steamgliders flying round it.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: four recordings of 2014, and
  the client tables of the build this server serves):

    * a glowing pad in the middle of the tower's base takes a player who steps on it to the middle of
      the platform on top, about 1 s later, with no cast;
    * using one of the two Rocket Launchers on the platform's rim ("Equipping Rocket Launcher")
      starts the challenge and gives the player the launcher (Spell4 47730, a DisguiseOutfit), which
      the end of the run takes back;
    * packs of Ivory Gliders (49701) fly round the tower above and below the platform from the start,
      and Cerulean Gliders (49702), larger, come later and fight the player beside the platform; a
      glider shot down counts one, the Cerulean one too;
    * the challenge's ability is Target Painting (77109): in the client this server serves, a 3 s
      volley of rockets at the gliders in a 45 m cone in front of the player (seven Rocket Barrages,
      each a Sidewinder Missile: 40% of an Ivory Glider's health and 20% to those beside it, 10% and 5%
      of a Cerulean's), cast from the challenge tracker's button. The recordings of 2014 show an older
      form (a 40 kill goal, one rocket at the selected glider); the client's tables say 30 and the
      cone, and this server follows the client.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): the pad's reach and delay
  (`pad_range/0`, `pad_ms/0`); the packs (`packs/0`: three of three Ivory Gliders on circles round
  the tower at `speed/0`, each glider shot down replaced after `ivory_respawn_ms/0`); the Cerulean
  Gliders (`ceruleans/0` of them from `cerulean_after_ms/0` after the gliders came, each replaced
  after `cerulean_respawn_ms/0`); the gliders leave `linger_ms/0` after the last run on the plot
  ended. A glider counts for the player who shot it down (`Steamglider`); Target Painting's casts
  count nothing by themselves (`BezgelorWorld.Challenge`). This server shows no challenge tracker
  button, so the launcher's aura shows the bar that holds Target Painting (ActionBarShortcutSet 448,
  `BezgelorWorld.Spell.AuraEffects`) while the player holds the launcher. A glider's kill gives no
  experience (`experience: false`): they come back in seconds. The Tornado (49756) of the
  client's tables is left out: no source shows what it did.

  Logs `[Steamglider]`.
  """
  use BezgelorWorld.Script, creature: [49_790], name: "AntiAirTeleporter"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 989
  @plug 193
  @teleporter 49_790
  @destination 49_791
  @launcher 49_724
  @ivory 49_701
  @cerulean 49_702
  @equipped 47_730
  @painting 77_109

  # The tower's axis, as an offset from the cell's centre (PRP_Building_SniperTower_Generic_000).
  @axis {0.79, -0.35}

  # The packs: three circles round the tower's axis, {radius, height above the cell's ground,
  # direction (1 anticlockwise seen from above, -1 clockwise)}. Guess, after the recordings: packs of
  # two to four gliders all round the tower, above the platform (23.7 m) and below it, near it and
  # out to about 35 m.
  @packs [{16.0, 32.0, 1}, {24.0, 17.0, -1}, {32.0, 27.0, 1}]
  @pack_size 3

  @doc "Challenge 989."
  def challenge, do: @challenge

  @doc "The Teleporter (49790), the Teleport Destination (49791) and the Rocket Launcher (49724)."
  def teleporter, do: @teleporter
  def destination, do: @destination
  def launcher, do: @launcher

  @doc "The Ivory Glider (49701) and the Cerulean Glider (49702)."
  def ivory, do: @ivory
  def cerulean, do: @cerulean

  @doc "Spell4 47730, Rocket Launcher Equipped: the launcher a running player carries."
  def equipped, do: @equipped

  @doc "Spell4 77109, Target Painting: the challenge's ability."
  def painting, do: @painting

  @doc "The packs: `[{radius, height, direction}]` round the tower's axis (see the module attribute)."
  def packs, do: @packs

  @doc "Gliders in a pack."
  def pack_size, do: @pack_size

  @doc "How far apart along its circle the gliders of a pack fly (m), and their heights about it."
  def spacing, do: 3.0
  def heights, do: [0.0, 1.5, -1.5]

  @doc "How fast the Ivory Gliders fly (m/s; a guess)."
  def speed, do: 8.0

  @doc "Points of a lap's path (a polygon round the circle)."
  def lap_points, do: 16

  @doc "How long after an Ivory Glider is shot down another takes its place (ms)."
  def ivory_respawn_ms, do: 4_000

  @doc "How many Cerulean Gliders fight at once, and from when (ms after the gliders came; recordings: from 0:53, 43 s into the run)."
  def ceruleans, do: 2
  def cerulean_after_ms, do: 45_000

  @doc "How long after a Cerulean Glider is shot down another comes (ms)."
  def cerulean_respawn_ms, do: 10_000

  @doc "Where a Cerulean Glider comes from: so far from the axis, so high (m)."
  def cerulean_from, do: {25.0, 30.0}

  @doc "How long after the last run ended the gliders leave (ms)."
  def linger_ms, do: 30_000

  @doc "How close to the pad's middle a player is on it (m, and up or down)."
  def pad_range, do: {1.5, 3.0}

  @doc "How long a player stands on the pad before it takes them up (ms; recordings: about 1 s)."
  def pad_ms, do: 1_000

  @doc "How often the tower looks at its pad, its gliders and its runs (ms)."
  def watch_ms, do: 250

  @doc "The slots: `{:ivory, pack, index}` for each glider of each pack, `{:cerulean, index}`."
  def ivory_slots,
    do: for(p <- 0..(length(@packs) - 1), i <- 0..(@pack_size - 1), do: {:ivory, p, i})

  def cerulean_slots, do: for(i <- 0..(ceruleans() - 1), do: {:cerulean, i})

  @doc """
  Where the glider of an Ivory slot is `ms` after the gliders came: on its pack's circle, the pack
  starting a third of a turn from the one before, its gliders `spacing/0` m behind each other.
  `{angle, {dx, dy, dz}}`, the offset from the cell's centre and ground.
  """
  @spec flight({:ivory, non_neg_integer(), non_neg_integer()}, number()) ::
          {float(), {float(), float(), float()}}
  def flight({:ivory, p, i}, ms) do
    {radius, _height, dir} = Enum.at(@packs, p)

    angle =
      p * 2 * :math.pi() / length(@packs) - dir * i * spacing() / radius +
        dir * speed() / radius * ms / 1000

    {angle, at({:ivory, p, i}, angle)}
  end

  @doc "The offset of an Ivory slot's glider at `angle` on its circle."
  def at({:ivory, p, i}, angle) do
    {radius, height, _dir} = Enum.at(@packs, p)
    {ax, az} = @axis

    {ax + radius * :math.cos(angle), height + Enum.at(heights(), i),
     az + radius * :math.sin(angle)}
  end

  @doc "How long a lap of a pack's circle takes (ms)."
  def lap_ms({:ivory, p, _i}) do
    {radius, _height, _dir} = Enum.at(@packs, p)
    round(2 * :math.pi() * radius / speed() * 1000)
  end

  @doc """
  One lap from `angle` as a pose's samples (`{ms, position, look}`) on a plot whose area is `area`:
  `lap_points/0` steps round the circle, each looking along it.
  """
  def lap({:ivory, p, _i} = slot, angle, area) do
    {_radius, _height, dir} = Enum.at(@packs, p)
    ms = lap_ms(slot)
    n = lap_points()

    for k <- 0..n do
      a = angle + dir * 2 * :math.pi() * k / n
      look = a + dir * 0.3

      {div(ms * k, n), PlugChallenges.place(at(slot, a), area),
       PlugChallenges.place(at(slot, look), area)}
    end
  end

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    if (Context.spawn_data(ctx) || %{})[:plug] == @plug do
      {[
         {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
         {:auto_attack, :self, false},
         {:timer, :watch, watch_ms()}
       ],
       %{runners: MapSet.new(), pad: %{}, flying: nil, laps: %{}, refill: %{}, idle_since: nil}}
    else
      {[], %{runners: MapSet.new()}}
    end
  end

  @impl true
  def on_unload(ctx) do
    s = Context.state(ctx)

    for(slot <- ivory_slots() ++ cerulean_slots(), do: {:despawn, {:spawned, slot}}) ++
      for p <- s.runners, do: {:remove_aura, p, @equipped}
  end

  # A launcher was taken up (`RocketLauncher`): the player runs the challenge, and the gliders come.
  @impl true
  def on_signal(:armed, %{player: player, plot: plot}, ctx) do
    s = Context.state(ctx)

    if plot == plot(ctx) and Map.has_key?(s, :flying) do
      Logger.debug("[Steamglider] #{player} took a rocket launcher on plot #{inspect(plot)}")
      now = Context.now(ctx)
      flying = s.flying || %{t0: now}
      {[], %{s | runners: MapSet.put(s.runners, player), flying: flying, idle_since: nil}}
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)
    area = area(ctx)

    {pad_actions, s} = pad(ctx, s, now)
    {end_actions, s} = ends(ctx, s, now)
    {flight_actions, s} = if area && s.flying, do: fly(ctx, s, now, area), else: {[], s}

    {pad_actions ++ end_actions ++ flight_actions ++ [{:timer, :watch, watch_ms()}], s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The pad: a player on it for `pad_ms/0` is put in the middle of the platform.
  defp pad(ctx, s, now) do
    {reach, up} = pad_range()

    on =
      case Context.owner(ctx) do
        %{position: {x, y, z}} ->
          for p <- Context.players(ctx),
              p.alive?,
              {px, py, pz} = p.position,
              (px - x) ** 2 + (pz - z) ** 2 <= reach * reach and abs(py - y) <= up,
              do: p.guid

        _ ->
          []
      end

    since = Map.new(on, &{&1, Map.get(s.pad, &1, now)})
    up_now = for {p, t} <- since, now - t >= pad_ms(), do: p

    actions =
      case {up_now, destination_point(ctx)} do
        {[_ | _], {_, _, _} = top} ->
          Logger.debug(
            "[Steamglider] #{inspect(up_now)} up the tower on plot #{inspect(plot(ctx))}"
          )

          for p <- up_now, do: {:push, p, top}

        _ ->
          []
      end

    {actions, %{s | pad: Map.drop(since, up_now)}}
  end

  # The runs that ended give their launchers back; with none left, the gliders leave a while later.
  defp ends(ctx, s, now) do
    ended = for p <- s.runners, Context.challenge(ctx, p, @challenge) == nil, do: p
    runners = MapSet.difference(s.runners, MapSet.new(ended))
    off = for p <- ended, do: {:remove_aura, p, @equipped}

    cond do
      MapSet.size(runners) > 0 or s.flying == nil ->
        {off, %{s | runners: runners, idle_since: nil}}

      s.idle_since == nil ->
        {off, %{s | runners: runners, idle_since: now}}

      now - s.idle_since >= linger_ms() ->
        Logger.debug("[Steamglider] the gliders leave plot #{inspect(plot(ctx))}")
        gone = for slot <- ivory_slots() ++ cerulean_slots(), do: {:despawn, {:spawned, slot}}

        {off ++ gone,
         %{s | runners: runners, flying: nil, laps: %{}, refill: %{}, idle_since: nil}}

      true ->
        {off, %{s | runners: runners}}
    end
  end

  # Each slot: its glider flies its lap again before the last one ends; a slot whose glider was shot
  # down is filled again after its respawn time, while someone runs the challenge.
  defp fly(ctx, s, now, area) do
    ms = now - s.flying.t0
    running? = MapSet.size(s.runners) > 0
    ceruleans? = running? and ms >= cerulean_after_ms()

    Enum.reduce(ivory_slots() ++ cerulean_slots(), {[], s}, fn slot, {actions, s} ->
      alive = alive(ctx, slot)
      at = Map.get(s.refill, slot)

      cond do
        alive != nil and match?({:ivory, _, _}, slot) ->
          if now >= Map.get(s.laps, slot, now) - 2 * watch_ms() do
            {angle, _} = flight(slot, ms)

            {actions ++ [{:pose, alive, lap(slot, angle, area)}],
             %{s | laps: Map.put(s.laps, slot, now + lap_ms(slot))}}
          else
            {actions, s}
          end

        alive != nil ->
          {actions, s}

        match?({:cerulean, _}, slot) and not ceruleans? ->
          {actions, s}

        not running? and Map.has_key?(s.laps, slot) ->
          {actions, s}

        at == nil and Map.has_key?(s.laps, slot) ->
          {actions, %{s | refill: Map.put(s.refill, slot, now + respawn_ms(slot))}}

        at != nil and now < at ->
          {actions, s}

        true ->
          {actions ++ spawn_slot(ctx, slot, ms, area),
           %{
             s
             | refill: Map.delete(s.refill, slot),
               laps: Map.put(s.laps, slot, now + lap_ms_of(slot))
           }}
      end
    end)
  end

  defp respawn_ms({:ivory, _, _}), do: ivory_respawn_ms()
  defp respawn_ms({:cerulean, _}), do: cerulean_respawn_ms()

  defp lap_ms_of({:ivory, _, _} = slot), do: lap_ms(slot)
  defp lap_ms_of({:cerulean, _}), do: 0

  defp spawn_slot(ctx, {:ivory, _, _} = slot, ms, area) do
    {angle, offset} = flight(slot, ms)
    data = Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])

    [
      {:despawn, {:spawned, slot}},
      {:spawn, @ivory, PlugChallenges.place(offset, area),
       keep_height: true, experience: false, tag: slot, script_data: data},
      {:set_flags, {:spawned, slot}, %{passive: true, stationary: true}},
      {:auto_attack, {:spawned, slot}, false},
      {:set_leash, {:spawned, slot}, 1_000.0},
      {:pose, {:spawned, slot}, lap(slot, angle, area)}
    ]
  end

  defp spawn_slot(ctx, {:cerulean, _} = slot, _ms, area) do
    {radius, height} = cerulean_from()
    {ax, az} = @axis
    angle = :rand.uniform() * 2 * :math.pi()
    offset = {ax + radius * :math.cos(angle), height, az + radius * :math.sin(angle)}
    data = Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])

    [
      {:despawn, {:spawned, slot}},
      {:spawn, @cerulean, PlugChallenges.place(offset, area),
       keep_height: true, aggro: true, experience: false, tag: slot, script_data: data},
      {:set_leash, {:spawned, slot}, 1_000.0}
    ]
  end

  # The live glider of a slot, or nil.
  defp alive(ctx, slot) do
    Enum.find(Context.spawned(ctx, slot), fn guid ->
      match?(%{alive?: true}, Context.creature(ctx, guid))
    end)
  end

  # The middle of the platform: the plot's Teleport Destination.
  defp destination_point(ctx) do
    with %{position: here} <- Context.owner(ctx),
         [_ | _] = tops <- Context.creatures(ctx, @destination) do
      Enum.min_by(tops, &Context.distance(&1.position, here)).position
    else
      _ -> nil
    end
  end

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]

  @doc false
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.RocketLauncher do
  @moduledoc """
  The Anti-Air Defense Tower's Rocket Launchers (Creature2 49724, "Equipping Rocket Launcher"): a
  use starts Steamglider Flurry, gives the player the launcher (Spell4 47730) and tells the tower
  (`BezgelorWorld.Scripts.Housing.SteamgliderFlurry`), whose gliders come; a running player who
  uses one again takes the launcher up again.
  """
  use BezgelorWorld.Script, creature: [49_724], name: "RocketLauncher"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.SteamgliderFlurry

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:activate, :plain] do
    if Context.challenge(ctx, player, SteamgliderFlurry.challenge()) == nil,
      do: [
        {:challenge, player, :start, SteamgliderFlurry.challenge()},
        {:timer, {:armed, player}, 0}
      ],
      else: [{:apply_aura, player, SteamgliderFlurry.equipped()}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Started without this unit (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: id}, _ctx),
    do: if(id == SteamgliderFlurry.challenge(), do: [{:timer, {:armed, player}, 0}], else: :ok)

  def on_signal(_name, _data, _ctx), do: :ok

  # Started (not on cooldown, on its plot): the launcher, and the tower hears of it.
  @impl true
  def on_timer({:armed, player}, _data, ctx) do
    if Context.challenge(ctx, player, SteamgliderFlurry.challenge()) != nil do
      [
        {:apply_aura, player, SteamgliderFlurry.equipped()},
        {:signal, {:creature_id, SteamgliderFlurry.teleporter()}, :armed,
         %{player: player, plot: SteamgliderFlurry.plot(ctx)}}
      ]
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.Steamglider do
  @moduledoc """
  The Anti-Air Defense Tower's Steamgliders (Ivory Glider 49701, Cerulean Glider 49702,
  `BezgelorWorld.Scripts.Housing.SteamgliderFlurry`): one shot down counts one for the player who
  shot it down, while that player runs Steamglider Flurry.
  """
  use BezgelorWorld.Script, creature: [49_701, 49_702], name: "Steamglider"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.SteamgliderFlurry

  @impl true
  def on_death(killer, ctx) when is_integer(killer) do
    if Context.player(ctx, killer) != nil and
         Context.challenge(ctx, killer, SteamgliderFlurry.challenge()) != nil,
       do: [{:challenge, killer, {:advance, 1}, SteamgliderFlurry.challenge()}],
       else: :ok
  end

  def on_death(_killer, _ctx), do: :ok
end
