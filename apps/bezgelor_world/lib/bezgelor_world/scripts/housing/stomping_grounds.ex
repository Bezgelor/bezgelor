defmodule BezgelorWorld.Scripts.Housing.StompingGrounds do
  @moduledoc """
  Stomping Grounds (challenge 988), the challenge of the Magma Flow (plug 379): stamp out 25 fires in
  3:00. The Crazed Fire Elemental (Creature2 49011) floats over the lava by
  `BezgelorWorld.Housing.PlugChallenges`; this module is its script, which keeps the plot's fires.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: a recording, and the client
  tables):

    * ten Fire Patches (49056, 49078 to 49081, 49083 to 49087) burn on the grass beside the lava, one
      on each of the plug's ten fire spawn points;
    * a player who steps on one puts it out, and it counts one; the first starts the challenge (the
      tracker appears at 1/25);
    * the elemental lights them again (Spell4 47227, Light Fire), with a line in a speech bubble (texts
      444875 to 444878 and 444881);
    * from the second fire on, a Primal Blaze (49180, level 15 to 50) comes about every 9 s and
      attacks the player; it counts nothing.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): where the ten fires are
  (`spots/0`); the elemental lights a fire that has been out for `out_ms/0` again, one every
  `light_ms/0`, and speaks one time in `1 / line_share/0`; a Primal Blaze every `blaze_ms/0` beside a
  running player, at that player's level, at most `max_blazes/0` at once; they leave when nobody on
  the plot runs the challenge.

  Logs `[Stomping]`.
  """
  use BezgelorWorld.Script, creature: [49_011], name: "CrazedFireElemental"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 988
  @elemental 49_011
  @blaze 49_180
  @light_fire 47_227
  @lines [444_875, 444_876, 444_877, 444_878, 444_881]

  # Fire Patch => its offset from the cell's centre and ground: on the grass and ash on both sides
  # of the lava, clear of the cell's rocks, logs and of the fires it draws itself. A guess after the
  # recording (fires by the logs, stumps and bushes at the lava's edges); no source gives their places.
  @spots %{
    49_056 => {8.5, 0.3, -5.0},
    49_078 => {6.5, 0.25, -12.0},
    49_079 => {-9.5, 0.45, -9.5},
    49_080 => {-9.5, 0.2, -19.5},
    49_081 => {-9.0, 0.3, 1.0},
    49_083 => {-7.5, 0.5, 9.0},
    49_084 => {-9.5, 0.8, 20.0},
    49_085 => {9.0, 0.4, 8.5},
    49_086 => {10.5, 0.05, 15.5},
    49_087 => {5.5, 0.4, 27.5}
  }

  @doc "Challenge 988."
  def challenge, do: @challenge

  @doc "The Crazed Fire Elemental (Creature2 49011)."
  def elemental, do: @elemental

  @doc "The Primal Blaze (Creature2 49180)."
  def blaze, do: @blaze

  @doc "Spell4 47227, Light Fire."
  def light_fire, do: @light_fire

  @doc "The Fire Patches and where they burn: `%{creature2_id => offset}` from the cell's centre and ground."
  def spots, do: @spots

  @doc "The elemental's lines (text ids)."
  def lines, do: @lines

  @doc "How long a fire stays out before the elemental lights it again (ms; a guess)."
  def out_ms, do: 8_000

  @doc "How long between two fires the elemental lights (ms; a guess)."
  def light_ms, do: 3_000

  @doc "The share of the fires it lights with a line (a guess)."
  def line_share, do: 0.5

  @doc "How long between two Primal Blazes (ms; a recording: about 9 s)."
  def blaze_ms, do: 9_000

  @doc "From which fire of a run on the Primal Blazes come (a recording: the second)."
  def blaze_from, do: 2

  @doc "How many Primal Blazes are on the plot at once at most (a guess)."
  def max_blazes, do: 4

  @doc "A Primal Blaze's level range (its Creature2 row)."
  def blaze_levels, do: 15..50

  @doc "How far from the player a Primal Blaze appears (m; a guess)."
  def blaze_distance, do: 6.0

  @doc "How often the elemental looks at its plot (ms)."
  def watch_ms, do: 500

  @doc "A player's level held within the Primal Blaze's range."
  @spec blaze_level(integer() | nil) :: integer()
  def blaze_level(level) when is_integer(level), do: level |> max(15) |> min(50)
  def blaze_level(_level), do: 15

  @doc """
  The fire the elemental lights next: of the fires that are out (`%{fire => since}`), the one out
  longest, once it has been out for `out_ms/0` and `light_ms/0` have passed since the last it lit; else nil.
  """
  @spec next_fire(%{pos_integer() => integer()}, integer() | nil, integer()) ::
          pos_integer() | nil
  def next_fire(out, last_lit, now) do
    ready = for {fire, since} <- out, now - since >= out_ms(), do: {since, fire}

    if ready != [] and (last_lit == nil or now - last_lit >= light_ms()),
      do: ready |> Enum.min() |> elem(1)
  end

  @impl true
  def on_load(ctx) do
    base = [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]

    state = %{out: %{}, lit_at: nil, runners: MapSet.new(), blaze_at: nil}

    if area(ctx) != nil,
      do:
        {base ++
           Enum.flat_map(Map.keys(@spots), &light(ctx, &1)) ++ [{:timer, :watch, watch_ms()}],
         state},
      else: {base, state}
  end

  @impl true
  def on_unload(_ctx),
    do: [
      {:despawn, {:spawned, :blaze}}
      | for({f, _} <- @spots, do: {:despawn, {:spawned, {:fire, f}}})
    ]

  # A player stepped on a fire (`FirePatch`): it goes out and counts; the first one starts the run.
  @impl true
  def on_signal(:stomped, %{player: player, fire: fire, plot: plot}, ctx) do
    s = Context.state(ctx)

    if plot == plot(ctx) and Map.has_key?(@spots, fire) and not Map.has_key?(s.out, fire) do
      now = Context.now(ctx)
      Logger.debug("[Stomping] #{player} put out fire #{fire} on plot #{inspect(plot)}")

      start =
        if Context.challenge(ctx, player, @challenge) == nil,
          do: [{:challenge, player, :start, @challenge}],
          else: []

      {[{:despawn, {:spawned, {:fire, fire}}}] ++
         start ++ [{:challenge, player, {:advance, 1}, @challenge}],
       %{s | out: Map.put(s.out, fire, now)}}
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)
    {light_actions, s} = relight(ctx, s, now)
    {blaze_actions, s} = blazes(ctx, s, now)
    {light_actions ++ blaze_actions ++ [{:timer, :watch, watch_ms()}], s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The elemental casts Light Fire at the place, and the fire burns there again.
  defp relight(ctx, s, now) do
    case next_fire(s.out, s.lit_at, now) do
      nil ->
        {[], s}

      fire ->
        line =
          if runners(ctx) != [] and :rand.uniform() < line_share(),
            do: [{:say, :self, {:line, Enum.random(@lines)}}],
            else: []

        {light(ctx, fire) ++ [{:cast, :self, @light_fire, {:spawned, {:fire, fire}}}] ++ line,
         %{s | out: Map.delete(s.out, fire), lit_at: now}}
    end
  end

  defp light(ctx, fire) do
    data = Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])

    [
      {:spawn, fire, PlugChallenges.place(@spots[fire], area(ctx)),
       keep_height: true, tag: {:fire, fire}, script_data: data}
    ]
  end

  # A Primal Blaze beside a player who has put out `blaze_from/0` fires, every `blaze_ms/0`.
  defp blazes(ctx, s, now) do
    ready = for {p, %{count: n}} <- runners(ctx), n >= blaze_from(), do: p

    alive =
      Enum.count(
        Context.spawned(ctx, :blaze),
        &match?(%{alive?: true}, Context.creature(ctx, &1))
      )

    cond do
      runners(ctx) == [] ->
        gone =
          if Context.spawned(ctx, :blaze) == [], do: [], else: [{:despawn, {:spawned, :blaze}}]

        {gone, %{s | blaze_at: nil}}

      ready == [] or alive >= max_blazes() or (s.blaze_at != nil and now < s.blaze_at) ->
        {[], s}

      true ->
        p = Enum.random(ready)

        {[
           {:spawn, @blaze, blaze_place(p.position, area(ctx)),
            keep_height: true, level: blaze_level(p.level), aggro: true, tag: :blaze}
         ], %{s | blaze_at: now + blaze_ms()}}
    end
  end

  # `blaze_distance/0` m from the player, in any direction, kept on the plot.
  defp blaze_place({x, y, z}, area) do
    angle = :rand.uniform() * 2 * :math.pi()
    px = x + blaze_distance() * :math.cos(angle)
    pz = z + blaze_distance() * :math.sin(angle)

    {px |> max(area.x_min + 1.0) |> min(area.x_max - 1.0), y / 1,
     pz |> max(area.z_min + 1.0) |> min(area.z_max - 1.0)}
  end

  defp runners(ctx) do
    for p <- Context.players(ctx),
        p.alive?,
        PlugChallenges.inside?(area(ctx), p.position),
        run = Context.challenge(ctx, p.guid, @challenge),
        run != nil,
        do: {p, run}
  end

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]
  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.FirePatch do
  @moduledoc """
  A Fire Patch of the Magma Flow (`BezgelorWorld.Scripts.Housing.StompingGrounds`): a living player
  who comes within `step_range/0` of it stamps it out, which the Crazed Fire Elemental hears.
  """
  use BezgelorWorld.Script,
    creature: [49_056, 49_078, 49_079, 49_080, 49_081, 49_083, 49_084, 49_085, 49_086, 49_087],
    range: 1.5,
    sweep: true,
    name: "FirePatch"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.StompingGrounds

  @doc "How close to a fire's middle a player steps on it (m; a guess after the model's width)."
  def step_range, do: 1.5

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self,
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    with true <- Map.get(p, :alive?, true),
         %{creature_id: fire} <- Context.owner(ctx) do
      [
        {:signal, {:creature_id, StompingGrounds.elemental()}, :stomped,
         %{player: player, fire: fire, plot: (Context.spawn_data(ctx) || %{})[:plot]}}
      ]
    else
      _ -> :ok
    end
  end
end

defmodule BezgelorWorld.Scripts.Housing.PrimalBlaze do
  @moduledoc """
  A Primal Blaze of the Magma Flow (Creature2 49180, `BezgelorWorld.Scripts.Housing.StompingGrounds`):
  it attacks at once, and once it is back with no one to fight it is gone.
  """
  use BezgelorWorld.Script, creature: [49_180], name: "PrimalBlaze"

  @impl true
  def on_reset(_ctx), do: [{:despawn, :self}]
end
