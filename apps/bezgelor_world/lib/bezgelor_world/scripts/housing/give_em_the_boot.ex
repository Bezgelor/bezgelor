defmodule BezgelorWorld.Scripts.Housing.GiveEmTheBoot do
  @moduledoc """
  Give 'Em the Boot (challenge 1096), the challenge of the Strain Maw (plug 515): "Kick Corrupted
  Jabbits into the maw without killing all the Slippery Jabbits", 20 in 2:45. Its Box of Sweet Kicks
  and The Maw stand on the plot by `BezgelorWorld.Housing.PlugChallenges`; this module is The Maw's
  script (Creature2 62586, invisible), which keeps the jabbits.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: a recording, and the client
  tables):

    * using the Box of Sweet Kicks (62670, "Putting On the Kicks") starts it: the player wears the
      kicks (Spell4 72268, "These Kicks") and a floating bar of their own, and four banners say what to
      do (texts 611546 to 611549);
    * the kick (Spell4 72335, a 60 degree cone from 1.5 to 8.5 m) throws the jabbits it hits 11 m
      away from the player in 1.5 s, stuns the corrupted ones and kills a Slippery Jabbit;
    * Grody Peepers (61615) wander round the maw and Grody Lickers (61616) chase the player, in waves
      with a banner each ("Kick the chasing jabbits into the maw!", "Kick all 12 corrupted jabbits
      into the maw!"); a corrupted jabbit in the maw is swallowed;
    * the 2014 client counted six waves and had three kicks; the client's tables (build 16042) have
      one kick and count 20.

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * a corrupted jabbit swallowed counts one for the player whose kick put it there: a kicked one that
      lands within `swallow_m/0` of the maw's middle is pulled down and killed;
    * three waves of 4 Peepers, 4 Lickers and 12 of both (`waves/0`, 20 in all), the next `pause_ms/0`
      after the last of a wave is swallowed, and round again while someone runs the challenge;
    * `slippery/0` Slippery Jabbits wander among them; a kick kills one, and with none left the run of
      every player on the plot fails;
    * the jabbits go round the pit, never over it (`step_toward/2`), and one that was kicked is left
      alone until it has landed and its stun is over (`held_ms/0`);
    * a corrupted jabbit takes no damage: the maw is its only end. It is spawned hostile to
      players (faction 218), as a kick moves only what its caster can fight; it never attacks;
    * no bar of the client holds this kick: the aura shows the one-button bar of a kick it does
      have, whose button casts this one (`BezgelorWorld.Spell.AuraEffects.bar_spell/2`).

  Logs `[Boot]`.
  """
  use BezgelorWorld.Script, creature: [62_586], name: "StrainMaw"

  require Logger

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  @challenge 1096
  @maw 62_586
  @box 62_670
  @slippery 61_614
  @peeper 61_615
  @licker 61_616
  @kick 72_335
  @kicks 72_268
  @hostile 218
  @start_banners [611_546, 611_547, 611_548, 611_549]
  @waves [
    {611_546, List.duplicate(@peeper, 4)},
    {587_367, List.duplicate(@licker, 4)},
    {587_363, List.duplicate(@peeper, 6) ++ List.duplicate(@licker, 6)}
  ]

  # The grass round the pit, above the plot's ground.
  @grass 0.2

  @doc "Challenge 1096."
  def challenge, do: @challenge

  @doc "The Maw (Creature2 62586)."
  def maw, do: @maw

  @doc "The Box of Sweet Kicks (Creature2 62670)."
  def box, do: @box

  @doc "The Slippery Jabbit (61614), the one to spare."
  def slippery_jabbit, do: @slippery

  @doc "The corrupted jabbits: the Grody Peeper (61615) and the Grody Licker (61616)."
  def corrupted, do: [@peeper, @licker]

  @doc "Spell4 72335, the kick."
  def kick, do: @kick

  @doc "Spell4 72268, These Kicks: the aura a running player wears."
  def kicks, do: @kicks

  @doc "The banners of the start (text ids), shown `banner_ms/0` apart."
  def start_banners, do: @start_banners

  @doc "The waves, `[{banner text, [creature2 id]}]`."
  def waves, do: @waves

  @doc "How long between two banners of the start (ms; the recording: about 1 s)."
  def banner_ms, do: 1_000

  @doc "How long after a wave's last jabbit is swallowed the next comes (ms; a guess)."
  def pause_ms, do: 2_000

  @doc "How many Slippery Jabbits there are (a guess)."
  def slippery, do: 5

  @doc "How long a kick's throw takes (ms: its ForcedMove row), after which a jabbit has landed."
  def land_ms, do: 1_500

  @doc "How long a kicked jabbit is left alone (ms: the kick's stun is 1.75 s)."
  def held_ms, do: 2_000

  @doc "How close to the maw's middle a kicked jabbit falls in (m: the pit's steep side)."
  def swallow_m, do: 7.0

  @doc "How long a swallowed jabbit takes down to the mouth (ms)."
  def fall_ms, do: 600

  @doc "How far from the maw's middle the jabbits keep, and where they wander (m, from .. to)."
  def clear_m, do: 9.5
  def ring, do: {10.5, 13.0}

  @doc "How fast a jabbit wanders and how fast a Licker chases (m/s; guesses)."
  def wander_speed, do: 2.5
  def chase_speed, do: 5.0

  @doc "How near a Licker comes to the player (m)."
  def chase_stop, do: 2.0

  @doc "How often the maw looks at its jabbits (ms)."
  def watch_ms, do: 500

  @doc """
  The next leg of a jabbit at `{x, z}` that wants to be at `{tx, tz}`, both from the maw's middle:
  straight there when the way keeps `clear_m/0` from the middle, else up to an eighth of a turn
  round it, the short way, on the wandering ring.
  """
  @spec step_toward({number(), number()}, {number(), number()}) :: {float(), float()}
  def step_toward({x, z} = from, {tx, tz} = to) do
    if passes(from, to) >= clear_m() do
      {tx / 1, tz / 1}
    else
      here = :math.atan2(z, x)
      turn = shortest(:math.atan2(tz, tx) - here)
      eighth = :math.pi() / 4
      angle = here + (turn |> max(-eighth) |> min(eighth))
      {near, far} = ring()
      # (its chord comes nearer the middle than its ends)
      radius = :math.sqrt(x * x + z * z) |> max(near + 0.5) |> min(far)
      {radius * :math.cos(angle), radius * :math.sin(angle)}
    end
  end

  # How near the way from one point to another comes to the middle.
  defp passes({ax, az}, {bx, bz}) do
    {dx, dz} = {bx - ax, bz - az}
    len2 = dx * dx + dz * dz
    t = if len2 < 1.0e-6, do: 0.0, else: (-(ax * dx + az * dz) / len2) |> max(0.0) |> min(1.0)
    :math.sqrt((ax + t * dx) ** 2 + (az + t * dz) ** 2)
  end

  defp shortest(angle) do
    turn = 2 * :math.pi()
    a = :math.fmod(angle, turn)

    cond do
      a > :math.pi() -> a - turn
      a < -:math.pi() -> a + turn
      true -> a
    end
  end

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
       {:auto_attack, :self, false}
     ], idle(MapSet.new())}
  end

  defp idle(runners),
    do: %{runners: runners, wave: nil, next_at: nil, held: %{}, legs: %{}, eaten: MapSet.new()}

  @impl true
  def on_unload(ctx),
    do: clear() ++ for(p <- Context.state(ctx).runners, do: {:remove_aura, p, @kicks})

  # The box was used (`BoxOfSweetKicks`): the player runs the challenge; the first one brings the
  # jabbits.
  @impl true
  def on_signal(:kicks_on, %{player: player, plot: plot}, ctx) do
    s = Context.state(ctx)

    cond do
      plot != plot(ctx) ->
        :ok

      s.wave == nil ->
        Logger.debug("[Boot] #{player} put the kicks on, plot #{inspect(plot)}")
        s = %{s | runners: MapSet.put(s.runners, player)}
        {actions, s} = wave(ctx, s, 0, false)

        {for(_ <- 1..slippery(), a <- jabbit(ctx, @slippery, :slippery), do: a) ++
           actions ++ [{:timer, :watch, watch_ms()}], s}

      true ->
        {[], %{s | runners: MapSet.put(s.runners, player)}}
    end
  end

  # A kick landed on units (`JabbitKick`): the corrupted ones fly, the Slippery ones die.
  def on_signal(:kicked, %{player: player, units: units}, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)
    flying = for g <- alive(ctx, :corrupted), g in units, not MapSet.member?(s.eaten, g), do: g
    squashed = for g <- alive(ctx, :slippery), g in units, do: g

    if flying != [] or squashed != [] do
      Logger.debug(
        "[Boot] #{player} kicked #{length(flying)} corrupted, #{length(squashed)} slippery"
      )

      held = Map.new(flying, &{&1, now + held_ms()})

      {for(g <- flying, do: {:timer, {:landed, g}, land_ms(), player}) ++
         for(g <- squashed, do: {:kill, g}), %{s | held: Map.merge(s.held, held)}}
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # A kicked jabbit came down: over the pit, the maw takes it, and it counts for its kicker.
  @impl true
  def on_timer({:landed, guid}, player, ctx) do
    s = Context.state(ctx)

    with false <- MapSet.member?(s.eaten, guid),
         %{alive?: true, position: {x, _, z}} <- Context.creature(ctx, guid),
         {mx, my, mz} <- middle(ctx),
         true <- :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) <= swallow_m() do
      Logger.debug("[Boot] the maw took #{guid}, kicked by #{player}")

      count =
        if Context.challenge(ctx, player, @challenge) != nil,
          do: [{:challenge, player, {:advance, 1}, @challenge}],
          else: []

      {[{:move_to, guid, {mx, my, mz}, 15.0}, {:timer, {:eaten, guid}, fall_ms()}] ++ count,
       %{s | eaten: MapSet.put(s.eaten, guid)}}
    else
      _ -> :ok
    end
  end

  def on_timer({:eaten, guid}, _data, _ctx), do: [{:despawn, guid}]

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)
    ended = for p <- s.runners, Context.challenge(ctx, p, @challenge) == nil, do: p
    off = for p <- ended, do: {:remove_aura, p, @kicks}
    s = %{s | runners: MapSet.difference(s.runners, MapSet.new(ended))}

    cond do
      MapSet.size(s.runners) == 0 ->
        Logger.debug("[Boot] the jabbits leave plot #{inspect(plot(ctx))}")
        {off ++ clear(), idle(MapSet.new())}

      alive(ctx, :slippery) == [] ->
        Logger.debug("[Boot] no Slippery Jabbit left on plot #{inspect(plot(ctx))}")

        {off ++
           for(p <- s.runners, do: {:challenge, p, :fail, @challenge}) ++
           [{:timer, :watch, watch_ms()}], s}

      true ->
        {wave_actions, s} = next_wave(ctx, s, now)
        {walk_actions, s} = walk(ctx, s, now)
        {off ++ wave_actions ++ walk_actions ++ [{:timer, :watch, watch_ms()}], s}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The last of a wave swallowed: the next comes after a pause.
  defp next_wave(ctx, s, now) do
    left = Enum.reject(alive(ctx, :corrupted), &MapSet.member?(s.eaten, &1))

    cond do
      left != [] -> {[], s}
      s.next_at == nil -> {[], %{s | next_at: now + pause_ms()}}
      now < s.next_at -> {[], s}
      true -> wave(ctx, s, rem(s.wave + 1, length(@waves)), true)
    end
  end

  # (the first wave's banner is the start's first, shown by the box)
  defp wave(ctx, s, i, banner?) do
    {text, ids} = Enum.at(@waves, i)
    Logger.debug("[Boot] wave #{i + 1}: #{length(ids)} corrupted, plot #{inspect(plot(ctx))}")

    banners =
      if banner?,
        do: for(p <- s.runners, do: {:packet, p, ServerStoryPanelCustomShow.new(:urgent, text)}),
        else: []

    {banners ++ Enum.flat_map(ids, &jabbit(ctx, &1, :corrupted)),
     %{s | wave: i, next_at: nil, held: %{}, legs: %{}, eaten: MapSet.new()}}
  end

  defp jabbit(ctx, id, tag) do
    {near, far} = ring()
    angle = :rand.uniform() * 2 * :math.pi()
    radius = near + :rand.uniform() * (far - near)
    at = on_grass(ctx, {radius * :math.cos(angle), radius * :math.sin(angle)})
    faction = if tag == :corrupted, do: [faction: @hostile], else: []

    [
      {:spawn, id, at,
       [keep_height: true, tag: tag, yaw: angle, script_data: Context.spawn_data(ctx)] ++ faction},
      {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: tag == :corrupted}},
      {:auto_attack, {:spawned, tag}, false},
      {:set_leash, {:spawned, tag}, 1_000.0}
    ]
  end

  # The jabbits nobody has just kicked: a Licker goes to the nearest running player, the others
  # wander, a new leg every few seconds.
  defp walk(ctx, s, now) do
    players =
      for p <- Context.players(ctx), MapSet.member?(s.runners, p.guid), p.alive?, do: p.position

    free =
      for g <- alive(ctx, :corrupted) ++ alive(ctx, :slippery),
          not MapSet.member?(s.eaten, g),
          Map.get(s.held, g, now) <= now,
          do: g

    Enum.reduce(free, {[], s}, fn g, {actions, s} ->
      %{creature_id: id, position: position} = Context.creature(ctx, g)
      from = from_middle(ctx, position)

      cond do
        id == @licker and players != [] ->
          player = players |> Enum.min_by(&Context.distance(&1, position))

          case near_player(from, from_middle(ctx, player)) do
            nil ->
              {actions, s}

            to ->
              {actions ++ [{:move_to, g, on_grass(ctx, step_toward(from, to)), chase_speed()}], s}
          end

        Map.get(s.legs, g, now) <= now ->
          {near, far} = ring()
          {x, z} = from
          angle = :math.atan2(z, x) + (:rand.uniform() - 0.5) * :math.pi() / 2
          radius = near + :rand.uniform() * (far - near)
          to = step_toward(from, {radius * :math.cos(angle), radius * :math.sin(angle)})

          {actions ++ [{:move_to, g, on_grass(ctx, to), wander_speed()}],
           %{s | legs: Map.put(s.legs, g, now + Enum.random(2_000..5_000))}}

        true ->
          {actions, s}
      end
    end)
  end

  # `chase_stop/0` m short of the player (a player over the pit: the edge on their side), or nil
  # when the jabbit is that near.
  defp near_player({x, z}, {px, pz}) do
    r = :math.sqrt(px * px + pz * pz)

    {px, pz} =
      cond do
        r >= clear_m() -> {px, pz}
        r < 0.01 -> {elem(ring(), 0), 0.0}
        true -> {px / r * elem(ring(), 0), pz / r * elem(ring(), 0)}
      end

    d = :math.sqrt((px - x) ** 2 + (pz - z) ** 2)

    if d > chase_stop() + 0.5 do
      k = chase_stop() / d
      {px + (x - px) * k, pz + (z - pz) * k}
    end
  end

  defp alive(ctx, tag) do
    for g <- Context.spawned(ctx, tag),
        match?(%{alive?: true}, Context.creature(ctx, g)),
        do: g
  end

  defp clear, do: [{:despawn, {:spawned, :corrupted}}, {:despawn, {:spawned, :slippery}}]

  defp middle(ctx), do: with(%{position: position} <- Context.owner(ctx), do: position)

  defp from_middle(ctx, {x, _, z}) do
    {mx, _, mz} = middle(ctx)
    {x - mx, z - mz}
  end

  defp on_grass(ctx, {x, z}) do
    {mx, _, mz} = middle(ctx)
    area = area(ctx)

    {(mx + x) |> max(area.x_min + 0.5) |> min(area.x_max - 0.5), area.y + @grass,
     (mz + z) |> max(area.z_min + 0.5) |> min(area.z_max - 0.5)}
  end

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]

  @doc false
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.BoxOfSweetKicks do
  @moduledoc """
  The Strain Maw's Box of Sweet Kicks (Creature2 62670): its use starts Give 'Em the Boot, gives the
  player the kicks (Spell4 72268, with their bar) and shows the start's four banners; The Maw
  (`BezgelorWorld.Scripts.Housing.GiveEmTheBoot`) brings the jabbits. A running player who uses it
  again puts the kicks on again.
  """
  use BezgelorWorld.Script, creature: [62_670], name: "BoxOfSweetKicks"

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.GiveEmTheBoot

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    if Context.challenge(ctx, player, GiveEmTheBoot.challenge()) == nil,
      do: [
        {:challenge, player, :start, GiveEmTheBoot.challenge()},
        {:timer, {:kicks_on, player}, 0}
      ],
      else: [{:apply_aura, player, GiveEmTheBoot.kicks()}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Started without this unit (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: id}, _ctx),
    do: if(id == GiveEmTheBoot.challenge(), do: [{:timer, {:kicks_on, player}, 0}], else: :ok)

  def on_signal(_name, _data, _ctx), do: :ok

  # Started (not on cooldown, on its plot): the kicks, the banners, and the maw hears of it.
  @impl true
  def on_timer({:kicks_on, player}, _data, ctx) do
    if Context.challenge(ctx, player, GiveEmTheBoot.challenge()) != nil do
      banners =
        for {text, i} <- Enum.with_index(GiveEmTheBoot.start_banners()),
            do: {:timer, {:banner, player, text}, i * GiveEmTheBoot.banner_ms()}

      [
        {:apply_aura, player, GiveEmTheBoot.kicks()},
        {:signal, {:creature_id, GiveEmTheBoot.maw()}, :kicks_on,
         %{player: player, plot: GiveEmTheBoot.plot(ctx)}}
      ] ++ banners
    else
      :ok
    end
  end

  def on_timer({:banner, player, text}, _data, _ctx),
    do: [{:packet, player, ServerStoryPanelCustomShow.new(:urgent, text)}]

  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.JabbitKick do
  @moduledoc """
  The kick of Give 'Em the Boot (Spell4 72335): the units it hit are told to The Maw
  (`BezgelorWorld.Scripts.Housing.GiveEmTheBoot`), whose jabbits they are.
  """
  use BezgelorWorld.Script, spell: [72_335], name: "JabbitKick"

  alias BezgelorWorld.Scripts.Housing.GiveEmTheBoot

  @impl true
  def on_cast(player, _spell4_id, [_ | _] = hit, _ctx) when is_integer(player),
    do: [
      {:signal, {:creature_id, GiveEmTheBoot.maw()}, :kicked, %{player: player, units: hit}}
    ]

  def on_cast(_player, _spell4_id, _hit, _ctx), do: :ok
end
