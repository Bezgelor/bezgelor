defmodule BezgelorWorld.Scripts.HoloVisions do
  @moduledoc """
  Holo-Visions (challenge 991, "Keep up with the Hologram", Western Grimvault): a Hololopp in the crashed ship
  who runs from the player. Its captured unit (Creature2 50595) can be used and did nothing, and the one the
  challenge counts (50581) stood nowhere, so the challenge had no start and no end.

  What the client and a recording (https://www.youtube.com/watch?v=ruuZRgLYlWQ&t=9269, 2018) show:

    * using the Hololopp starts the challenge with one of 4, 8 and 10 counted, and it is gone in a flash;
    * nine more make ten, and the client has nine places in a row in the challenge's zone 2751: WorldLocation2
      40168 to 40176, the first 35 m from the Hololopp. It also has nine checks of a retail script for this
      challenge (Prerequisite 20697 to 20705, type 47), one for each.

  The player of the recording loses it there, so what happens at the next place is ours
  (docs/design/designed-values.md, "Holo-Visions"): one hologram at a time, for the runner alone, in the order of the
  markers; it is caught by coming near (`reach/0`), as nothing makes 50581 usable, and the next one appears.

  The client offers the Hololopp only while the challenge is locked (its Prerequisite 20695), so 991 stays locked until
  the first use (`Challenge.unlocked_by_starter?/1`). Later runs start from the log, with the same count and the first
  place.

  Logs `[HoloVisions]`.
  """
  use BezgelorWorld.Script, creature: [50_595], name: "HoloVisions"

  require Logger

  alias BezgelorWorld.Script.Context

  @challenge 991
  @hologram 50_581

  # WorldLocation2 40168 to 40176.
  @places [
    {766.385, -998.422, -4047.295},
    {762.009, -1016.780, -4003.445},
    {844.651, -1016.578, -3968.545},
    {866.152, -1006.455, -3938.334},
    {888.249, -1047.177, -3925.734},
    {867.702, -1040.191, -3927.025},
    {818.130, -1040.787, -3927.410},
    {795.540, -1040.119, -3844.199},
    {821.366, -1019.656, -3763.999}
  ]
  @last length(@places)

  # The challenge's area, the crashed ship and its surroundings (WorldLocation2 41282, 277 m), from the Hololopp.
  @area_range 400.0

  @doc "Challenge 991."
  def challenge, do: @challenge

  @doc "Creature2 50581, the hologram that is caught."
  def hologram, do: @hologram

  @doc "Where the hologram appears, in order."
  def places, do: @places

  @doc "How close a player comes to catch it (m, three dimensions)."
  def reach, do: 5.0

  @doc "How often the Hololopp looks at who runs the challenge (ms)."
  def watch_ms, do: 500

  # `runs`: player => when the run ends (a run that ends at another time is another run) and the place it is at.
  @impl true
  def on_load(_ctx), do: {[{:timer, :watch, watch_ms()}], %{runs: %{}}}

  @impl true
  def on_unload(ctx), do: for({player, _} <- Context.state(ctx).runs, do: gone(player))

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    if Context.challenge(ctx, player, @challenge) == nil,
      do: [{:challenge, player, :start, @challenge}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    {over, runs} = Enum.split_with(s.runs, fn {p, run} -> ends_at(ctx, p) != run.ends_at end)
    runs = Map.new(runs)

    fresh =
      for %{guid: player} <- near(ctx),
          not Map.has_key?(runs, player),
          ends_at = ends_at(ctx, player),
          into: %{},
          do: {player, %{ends_at: ends_at, place: 1}}

    actions =
      Enum.map(over, fn {player, _} -> gone(player) end) ++
        Enum.flat_map(fresh, fn {player, _} ->
          Logger.debug("[HoloVisions] #{player} runs after the hologram")
          [{:challenge, player, {:advance, 1}, @challenge}, show(ctx, player, 1)]
        end)

    {actions ++ [{:timer, :watch, watch_ms()}], %{s | runs: Map.merge(runs, fresh)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The player caught up with the hologram at place `n` (`BezgelorWorld.Scripts.HoloVisions.Hologram`).
  @impl true
  def on_signal(:caught, %{player: player, place: n}, ctx) do
    s = Context.state(ctx)

    case s.runs[player] do
      %{place: ^n, ends_at: ends_at} = run ->
        if ends_at(ctx, player) == ends_at do
          next = if n < @last, do: [show(ctx, player, n + 1)], else: []

          {[gone(player), {:challenge, player, {:advance, 1}, @challenge} | next],
           %{s | runs: Map.put(s.runs, player, %{run | place: n + 1})}}
        else
          :ok
        end

      _ ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp show(ctx, player, n) do
    {:spawn, @hologram, Enum.at(@places, n - 1),
     keep_height: true,
     only_for: player,
     tag: {:hologram, player},
     script_data: %{runner: player, hololopp: ctx.owner, place: n}}
  end

  defp gone(player), do: {:despawn, {:spawned, {:hologram, player}}}

  defp ends_at(ctx, player) do
    case Context.challenge(ctx, player, @challenge) do
      %{ends_at: ends_at} -> ends_at
      _ -> nil
    end
  end

  defp near(ctx) do
    case Context.owner(ctx) do
      %{position: position} -> Context.players_in_range(ctx, position, @area_range)
      _ -> []
    end
  end

  defmodule Hologram do
    @moduledoc "The hologram of Holo-Visions at one of its places: it tells the Hololopp when its runner is there."
    # (range: HoloVisions.reach/0; `sweep`: also when the player is past it between two looks)
    use BezgelorWorld.Script, creature: [50_581], range: 5.0, sweep: true, name: "Hologram"

    alias BezgelorWorld.Script.Context

    @impl true
    def on_load(_ctx) do
      [
        {:set_flags, :self,
         %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
        {:auto_attack, :self, false}
      ]
    end

    @impl true
    def on_enter_range(%{guid: player} = p, ctx) do
      case Context.spawn_data(ctx) do
        %{runner: ^player, hololopp: hololopp, place: n} ->
          if Map.get(p, :alive?, true),
            do: [{:signal, {:creature, hololopp}, :caught, %{player: player, place: n}}],
            else: :ok

        _ ->
          :ok
      end
    end
  end
end
