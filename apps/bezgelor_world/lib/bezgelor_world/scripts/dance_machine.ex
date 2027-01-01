defmodule BezgelorWorld.Scripts.DanceMachine do
  @moduledoc """
  Dan's Dancer Evolution! (challenge 1005), the dance machine in the Lair of the Black Hoods in Thayd (GitHub
  #1582). This is the script of the machine (Creature2 52873, "Arcade").

  From the client's tables:

    * using the machine ("Inserting Coin", Spell4 58836) puts the player on the pad in front of the
      screen and holds them there for up to 33 s, for as long as challenge 1005 runs;
    * Spell4 56015, "Dance Action Bar", shows ActionBarShortcutSet 478 for the same 33 s on the same
      condition: Left, Down, Up and Right Arrow (Spell4 56011, 56014, 56013, 56012). What a button does
      is a signal to the retail server's script;
    * an arrow of its own colour for each direction (Creature2 47947 green left, 47950 yellow down, 47948
      red up, 47949 blue right), and units named "Green Start" and "Green Top": an arrow runs from a
      start to a top;
    * the medals are for 20, 25 and 30.

  From the captured world: four red arrows stand on the screen above the pad, 2 m apart. They point
  left, down, up and right, in the order of the buttons: the tops.

  Designed (docs/design/designed-values.md, "Dan's Dancer Evolution!"): how many arrows come, how fast they rise,
  how exact a press has to be and what a wrong press costs. Each dancer sees their own arrows alone,
  so two can dance at once.

  Logs `[Dance]`.
  """
  use BezgelorWorld.Script, creature: [52_873], name: "DanceMachine"

  require Logger

  alias BezgelorProtocol.Packets.World.ServerGameCameraRotation
  alias BezgelorWorld.Script.Context

  @challenge 1005
  @machine 52_873
  @bar 56_015

  # Each lane, in the order of the buttons: the button's Spell4, the arrow's Creature2, and the place
  # and rotation of the captured arrow at its top.
  @lanes %{
    left: %{
      button: 56_011,
      arrow: 47_947,
      top: {4281.986, -792.7858, -1923.082},
      rotation: {0.1149753, -0.03951497, -1.700295}
    },
    down: %{
      button: 56_014,
      arrow: 47_950,
      top: {4282.437, -792.7852, -1921.066},
      rotation: {2.141833, -1.556611, 2.706461}
    },
    up: %{
      button: 56_013,
      arrow: 47_948,
      top: {4282.884, -792.7241, -1919.132},
      rotation: {-1.376711, 1.436424, 3.09305}
    },
    right: %{
      button: 56_012,
      arrow: 47_949,
      top: {4283.309, -792.7978, -1917.16},
      rotation: {-2.9147, 0.0, 1.570796}
    }
  }

  # The camera turns to the screen: the facing of the pad (WorldLocation2 42398), looking up at it.
  @screen_yaw -1.574
  @screen_pitch 0.3
  @look_ms 1_500

  @arrows 38
  @first_ms 2_000
  @beat_ms 750
  @rise_ms 2_500
  @rise 6.0
  @early_ms 350
  @late_ms 500

  @doc "Challenge 1005."
  def challenge, do: @challenge

  @doc "The machine's Creature2 id."
  def machine, do: @machine

  @doc "The Spell4 whose aura shows the four buttons."
  def bar, do: @bar

  @doc "The lanes by name: the button (Spell4), the arrow (Creature2), its top and its rotation."
  def lanes, do: @lanes

  @doc "How many arrows a dance has."
  def arrows, do: @arrows

  @doc "The times of a dance (ms): the first arrow, one to the next, and how long one rises."
  def times, do: %{first: @first_ms, beat: @beat_ms, rise: @rise_ms}

  @doc "How much too early or too late a press may be (ms)."
  def window, do: %{early: @early_ms, late: @late_ms}

  @doc "The lane of a button (Spell4 id), or nil."
  def lane_of(spell4_id) do
    Enum.find_value(@lanes, fn {lane, %{button: button}} -> if button == spell4_id, do: lane end)
  end

  @doc """
  What a press of `lane` at `now` does to the arrows on their way (`number => {lane, at}`, `at` the moment an
  arrow is at its top): `{:hit, number}`, `{:missed, number}` for a press of another lane than the arrow that
  is due, or `:nothing` when none is due.
  """
  @spec judge(%{pos_integer() => {atom(), integer()}}, atom(), integer()) ::
          {:hit, pos_integer()} | {:missed, pos_integer()} | :nothing
  def judge(coming, lane, now) do
    due = for {n, {l, at}} <- coming, now >= at - @early_ms, now <= at + @late_ms, do: {n, l, at}
    nearest = fn arrows -> Enum.min_by(arrows, fn {n, _, at} -> {abs(now - at), n} end) end

    case {Enum.filter(due, fn {_, l, _} -> l == lane end), due} do
      {[_ | _] = own, _} -> {:hit, own |> nearest.() |> elem(0)}
      {[], [_ | _]} -> {:missed, due |> nearest.() |> elem(0)}
      {[], []} -> :nothing
    end
  end

  # -- the machine ----------------------------------------------------------------------------------------

  @impl true
  def on_load(_ctx), do: {[], %{dances: %{}}}

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    dancing? = Map.has_key?(state(ctx).dances, player)
    start = [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}]

    case Context.challenge(ctx, player, @challenge) do
      nil -> start
      _ when dancing? -> :ok
      # Begun from the challenge log or by a group member's offer, away from the machine: the dance and its clock begin here.
      _ -> [{:challenge, player, :fail, @challenge} | start]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:started, player}, _data, ctx) do
    {gone, s} = over(ctx, player)

    if running?(ctx, player) do
      Logger.debug("[Dance] #{player} dances")
      dance = %{began: now(ctx), coming: %{}}

      {gone ++
         [
           {:apply_aura, player, @bar},
           {:timer, {:look, player}, @look_ms},
           {:timer, {:arrow, player}, @first_ms, 1}
         ], put_in(s.dances[player], dance)}
    else
      # (its cooldown, say: the client was told)
      {gone, s}
    end
  end

  def on_timer({:look, player}, _data, ctx) do
    if running?(ctx, player),
      do: [
        {:packet, player, %ServerGameCameraRotation{yaw: @screen_yaw, pitch: @screen_pitch}}
      ],
      else: :ok
  end

  def on_timer({:arrow, player}, n, ctx) do
    case state(ctx).dances[player] do
      nil -> :ok
      dance -> if running?(ctx, player), do: rise(ctx, player, dance, n), else: over(ctx, player)
    end
  end

  # The arrow is past its top: too late for it.
  def on_timer({:past, player, n}, _data, ctx) do
    case state(ctx).dances[player] do
      %{coming: %{^n => _}} when n == @arrows -> over(ctx, player)
      %{coming: %{^n => _}} -> taken(ctx, player, n)
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A button was pressed (`Buttons`).
  @impl true
  def on_signal(:step, %{player: player, lane: lane}, ctx) do
    with %{coming: coming} <- state(ctx).dances[player], true <- running?(ctx, player) do
      case judge(coming, lane, now(ctx)) do
        {:hit, n} ->
          {gone, s} = taken(ctx, player, n)
          {[{:challenge, player, {:advance, 1}, @challenge} | gone], s}

        {:missed, n} ->
          taken(ctx, player, n)

        :nothing ->
          :ok
      end
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_unload(ctx), do: for(p <- Map.keys(state(ctx).dances), a <- elem(over(ctx, p), 0), do: a)

  # -- the arrows -----------------------------------------------------------------------------------------

  defp running?(ctx, player), do: Context.challenge(ctx, player, @challenge) != nil

  # Arrow `n` sets off from under its top, and the next one waits for its beat (counted from the start, so that
  # late timers do not add up).
  defp rise(ctx, player, dance, n) do
    {lane, %{arrow: arrow, top: {x, y, z} = top, rotation: {yaw, pitch, roll}}} =
      Enum.random(@lanes)

    from = {x, y - @rise, z}
    tag = tag(player, n)

    next =
      if n < @arrows,
        do: [
          {:timer, {:arrow, player}, max(dance.began + @first_ms + n * @beat_ms - now(ctx), 0),
           n + 1}
        ],
        else: []

    actions = [
      {:spawn, arrow, from,
       tag: tag, yaw: yaw, pitch: pitch, roll: roll, keep_height: true, only_for: player},
      {:set_flags, {:spawned, tag},
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:pose, {:spawned, tag}, [{0, from, top}, {@rise_ms, top, top}], :as_turned},
      {:timer, {:past, player, n}, @rise_ms + @late_ms}
    ]

    coming = Map.put(dance.coming, n, {lane, now(ctx) + @rise_ms})
    {actions ++ next, put_in(state(ctx).dances[player], %{dance | coming: coming})}
  end

  # A few arrows are on their way at once: their tags go round.
  defp tag(player, n), do: {:arrow, player, rem(n, 8)}

  defp taken(ctx, player, n) do
    {_, s} = pop_in(state(ctx), [:dances, player, :coming, n])
    {[{:despawn, {:spawned, tag(player, n)}}], s}
  end

  # The dance is over: its arrows go. (The bar and the hold end with the challenge, by their own rows.)
  defp over(ctx, player) do
    {dance, s} = pop_in(state(ctx), [:dances, player])

    gone =
      for n <- Map.keys((dance || %{coming: %{}}).coming),
          do: {:despawn, {:spawned, tag(player, n)}}

    {gone, s}
  end

  defmodule Buttons do
    @moduledoc "The four arrows of the dance's bar: a press tells the machine (`BezgelorWorld.Scripts.DanceMachine`)."
    use BezgelorWorld.Script, spell: [56_011, 56_012, 56_013, 56_014]

    alias BezgelorWorld.Scripts.DanceMachine

    @impl true
    def on_cast(player, spell4_id, _targets, _ctx) do
      [
        {:signal, {:creature_id, DanceMachine.machine()}, :step,
         %{player: player, lane: DanceMachine.lane_of(spell4_id)}}
      ]
    end
  end
end
