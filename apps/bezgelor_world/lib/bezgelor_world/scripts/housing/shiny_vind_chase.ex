defmodule BezgelorWorld.Scripts.Housing.ShinyVindChase do
  @moduledoc """
  Shiny Vind Chase (challenge 740), the challenge of the Lopp Party (plug 344): "Use the Celebratory
  Incense, then gather as many Shiny Vind as possible", 15 in 1:15. Its incense stands on the plot
  by `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`; this module is the Celebratory
  Incense's script (Creature2 42280), `BezgelorWorld.Scripts.Housing.ShinyVind` the Shiny Vind's
  (42278).

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md, two recordings, and the
  client tables):

    * using the incense ("Inhaling", 1 s, its activate spell 42746 "Celebratory Incense") starts the
      challenge, and the Datachron says "Inhaling the festive incense reveals the presence of shiny
      vind and makes you feel disoriented and light-headed." (text 389725);
    * the incense's spell is on its user for 45 s: Disorient, gravity at 0.35 and jumps 2.15 times
      as high (UnitPropertyModifier GravityMultiplier and JumpHeight), and a phase change;
    * Shiny Vind, small glowing yellow creatures, are scattered over the whole plot near the ground
      and among the lantern strings, several in view at once; the player runs and jumps into them,
      each one counts.

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * when the challenge starts, a Shiny Vind is spawned at each of `spots/0` for that player
      alone (the phase change the client's spell names is not built: the server has no phases);
      they are shown to that player while the incense's spell is on them and hidden while it is not
      (`watch_ms/0`); using the incense again brings it back;
    * a vind counts for that player when they come within `vind_range/0` m of it while the
      incense's spell is on them; it is gone, and is not replaced;
    * a player who runs the challenge and does not have the incense's spell `inhale_wait_ms/0` after
      using the incense is given it;
    * the vinds go when that player no longer runs the challenge.

  Logs `[Vind]`.
  """
  use BezgelorWorld.Script, creature: [42_280], name: "CelebratoryIncense"

  require Logger

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 740
  @vind 42_278
  @incense_spell 42_746
  @hint 389_725
  @datachron 23

  # Where the Shiny Vind float, as offsets from the cell's centre and ground (world 1961): six on the
  # dance floor (its top 0.8 m), eight on the grass around it, and eight among the lantern strings
  # between the floor's pole and the posts round it (4.5 to 5.5 m). Guess, after the recordings
  # (vinds near the ground and among the strings, over the whole plot); no source gives their places
  # or number.
  @spots [
    {-6.0, 1.4, -5.0},
    {7.0, 1.4, -6.0},
    {-6.0, 1.4, 6.0},
    {8.0, 1.4, 6.0},
    {12.0, 1.4, 0.0},
    {-9.0, 1.4, 0.0},
    {-1.0, 1.0, -16.0},
    {6.0, 1.0, -14.0},
    {-12.0, 1.0, -14.0},
    {14.0, 1.0, -14.0},
    {-14.0, 1.0, 2.0},
    {15.0, 1.0, 13.0},
    {0.0, 1.0, 14.0},
    {0.0, 1.0, -28.0},
    {-6.0, 4.5, -10.0},
    {7.0, 4.5, -10.0},
    {-6.0, 4.5, 10.0},
    {7.0, 4.5, 10.0},
    {0.0, 5.5, -6.0},
    {0.0, 5.5, 6.0},
    {-10.0, 5.0, 0.0},
    {11.0, 5.0, 0.0}
  ]

  @doc "Challenge 740."
  def challenge, do: @challenge

  @doc "The Shiny Vind's Creature2 id (42278)."
  def vind, do: @vind

  @doc "Spell4 42746, Celebratory Incense: the incense's activate spell, 45 s on its user."
  def incense_spell, do: @incense_spell

  @doc "Where the vinds float: offsets {dx, dy, dz} from the Lopp Party cell's centre and ground."
  def spots, do: @spots

  @doc "How close a player comes to a vind to gather it (m, three dimensions)."
  def vind_range, do: 2.0

  @doc "How often the incense looks at the players who run the challenge (ms)."
  def watch_ms, do: 500

  @doc "How long after a use of the incense its spell is looked for on the player (ms)."
  def inhale_wait_ms, do: 300

  @doc "The vinds' places on a plot whose area is `area`."
  @spec places(map()) :: [{float(), float(), float()}]
  def places(area), do: for(offset <- @spots, do: PlugChallenges.place(offset, area))

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:timer, :watch, watch_ms()}
     ], %{runs: %{}}}
  end

  @impl true
  def on_unload(ctx) do
    for {player, _} <- Context.state(ctx).runs, do: {:despawn, {:spawned, {:vind, player}}}
  end

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    if Context.challenge(ctx, player, @challenge) == nil do
      Logger.debug("[Vind] #{player} used the incense on plot #{inspect(plot(ctx))}")
      [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}]
    else
      [{:timer, {:inhaled, player}, inhale_wait_ms()}]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Started without this unit (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: @challenge}, _ctx),
    do: [{:timer, {:started, player}, 0}]

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:started, player}, _data, ctx) do
    s = Context.state(ctx)

    with %{} <- Context.challenge(ctx, player, @challenge),
         false <- Map.has_key?(s.runs, player),
         %{} = area <- (Context.spawn_data(ctx) || %{})[:area] do
      data = Map.merge(Context.spawn_data(ctx) || %{}, %{runner: player, incense: ctx.owner})

      spawns =
        for position <- places(area),
            do:
              {:spawn, @vind, position,
               keep_height: true, only_for: player, tag: {:vind, player}, script_data: data}

      {spawns ++
         hint(ctx, player) ++ [{:timer, {:inhaled, player}, inhale_wait_ms()}],
       %{s | runs: Map.put(s.runs, player, %{shown: true})}}
    else
      _ -> :ok
    end
  end

  def on_timer({:inhaled, player}, _data, ctx) do
    if Context.challenge(ctx, player, @challenge) != nil and
         not Context.has_aura?(ctx, player, @incense_spell),
       do: [{:apply_aura, player, @incense_spell}],
       else: :ok
  end

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)

    {actions, runs} =
      Enum.reduce(s.runs, {[], %{}}, fn {player, run}, {actions, runs} ->
        vinds = {:spawned, {:vind, player}}

        cond do
          Context.challenge(ctx, player, @challenge) == nil ->
            {[{:despawn, vinds} | actions], runs}

          (inhaled = Context.has_aura?(ctx, player, @incense_spell)) != run.shown ->
            step = if inhaled, do: {:show_to, player, vinds}, else: {:hide_from, player, vinds}
            {[step | actions], Map.put(runs, player, %{run | shown: inhaled})}

          true ->
            {actions, Map.put(runs, player, run)}
        end
      end)

    {Enum.reverse(actions) ++ [{:timer, :watch, watch_ms()}], %{s | runs: runs}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp hint(ctx, player) do
    case BezgelorData.get_text(@hint) do
      {:ok, text} ->
        [
          {:packet, player,
           %ServerChat{channel_type: @datachron, text: text, unit_id: ctx.owner || 0}}
        ]

      :error ->
        []
    end
  end

  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.ShinyVind do
  @moduledoc """
  A Shiny Vind (Creature2 42278) at the Lopp Party, spawned by the Celebratory Incense for a player
  who runs Shiny Vind Chase (`script_data.runner`): when that player comes within
  `ShinyVindChase.vind_range/0` m of it (on the way through too) with the incense's spell on them,
  it counts one and is gone (`BezgelorWorld.Scripts.Housing.ShinyVindChase`).
  """
  # (range: ShinyVindChase.vind_range/0)
  use BezgelorWorld.Script, creature: [42_278], range: 2.0, sweep: true, name: "ShinyVind"

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.ShinyVindChase

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:auto_attack, :self, false}
     ], %{taken: false}}
  end

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    s = Context.state(ctx)
    data = Context.spawn_data(ctx) || %{}
    challenge = ShinyVindChase.challenge()

    if not s.taken and player == data[:runner] and Map.get(p, :alive?, true) and
         Context.challenge(ctx, player, challenge) != nil and
         Context.has_aura?(ctx, player, ShinyVindChase.incense_spell()) do
      Logger.debug("[Vind] #{player} gathered a Shiny Vind")
      {[{:challenge, player, {:advance, 1}, challenge}, {:despawn, :self}], %{s | taken: true}}
    else
      :ok
    end
  end
end
