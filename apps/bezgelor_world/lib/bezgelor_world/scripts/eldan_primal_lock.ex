defmodule BezgelorWorld.Scripts.EldanPrimalLock do
  @moduledoc """
  The lock of High Henge's exo-lab in Galeras (world 51), after the Scientist mission "ANALYSIS: Eldan
  Primal Lock" (709, issue 4111). The mission's four scans were all there was: the buttons did nothing
  and the door behind them never opened.

  What the client says:

    * with the mission done the communicator tells (text 182969): "The exo-lab is sealed by a pattern of
      primal energies. You can now manipulate these elements by interacting with the control panels." The
      four Eldan Buttons (Creature2 19627-19630) are drawn in use from then on (prerequisite 6210, "mission
      709 is complete");
    * their activate spell (48456) sends one signal for each button (RavelSignal 7219-7222, by
      prerequisites 20590-20593) to a script of retail's that no table holds;
    * four creatures no capture has, "Eldan Puzzle Indicator One: Fire", "Two: Water", "Three: Earth"
      and "Four: Air" (19620, 19623-19625, "Scientist m709 Puzzle Piece 1" to "4"), and four world
      locations in a diamond 5 to 7 m above the middle of the buttons (14624-14627);
    * the Eldan Door (19618, "Scientist m709 Locked Puzzle Door"), and behind it a datacube, a Teleport
      Panel (19670), a Teleport Field (19671, a door) and a Teleport Pad (62739) in that field.

  So the lock has an order of the four buttons. The right button lights its element over the buttons, a
  wrong one puts all of them out. The fourth opens the door for `open_ms/0`; then it shuts, the lights go
  out and the lock draws a new order. Lights nobody adds to go out after `idle_ms/0`, and the order stays.

  The door has no switch on the inside. The Teleport Panel lowers the field for `field_ms/0`, and who
  steps on the pad then stands between the buttons again (WorldLocation2 14584, the mission's own place).

  Designed (docs/design/designed-values.md, "The Eldan Primal Lock"): the rule, the times, which light
  belongs to which button and place (the order of their ids), and where the pad leads. The lock is one for
  all who stand there, as its door is. Logs `[PrimalLock]`.
  """
  use BezgelorWorld.Script, map: [51]

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.PlayerPaths

  @buttons [19_627, 19_628, 19_629, 19_630]
  # Each button's light and where it hangs (WorldLocation2 14624 to 14627).
  @lights %{
    19_627 => {19_620, {4464.443, -674.053, -2851.396}},
    19_628 => {19_623, {4464.447, -675.052, -2850.396}},
    19_629 => {19_624, {4464.447, -674.052, -2849.396}},
    19_630 => {19_625, {4464.443, -673.052, -2850.396}}
  }
  @door 19_618
  @panel 19_670
  @field 19_671
  @pad_at {4430.071, -677.285, -2868.633}
  @pad_range 3.0
  @back_at 14_584

  # "Mission 709 is complete", the condition the buttons are drawn in use by.
  @done 6_210

  @open_ms 60_000
  @idle_ms 120_000
  @field_ms 30_000
  @pad_check_ms 500

  @doc "The four buttons."
  def buttons, do: @buttons

  @doc "The creature that is a button's light, and its place."
  def light(button), do: Map.fetch!(@lights, button)

  @doc "How long the door stays open (ms)."
  def open_ms, do: @open_ms

  @doc "How long lights nobody adds to stay (ms)."
  def idle_ms, do: @idle_ms

  @doc "How long the Teleport Field stays down (ms)."
  def field_ms, do: @field_ms

  @doc """
  A button is pressed while `lit` of the `order`'s buttons are lit: `:right`, `:open` for the last one,
  `:wrong`, or `:lit` for one whose light is on already (nothing happens).
  """
  @spec press([pos_integer()], non_neg_integer(), pos_integer()) :: :right | :open | :wrong | :lit
  def press(order, lit, button) do
    cond do
      button in Enum.take(order, lit) -> :lit
      Enum.at(order, lit) != button -> :wrong
      lit + 1 == length(order) -> :open
      true -> :right
    end
  end

  @impl true
  def on_load(_ctx) do
    lock = %{order: Enum.shuffle(@buttons), lit: 0, open: false, press: 0}
    {[], Map.merge(lock, %{field: 0, down: false, on_pad: MapSet.new()})}
  end

  @impl true
  def on_activate(%{guid: guid} = player, %{creature_id: button}, kind, ctx)
      when button in @buttons and kind in [:activate, :plain] do
    s = Context.state(ctx)

    if s.open or not done?(ctx, guid),
      do: :ok,
      else: pressed(press(s.order, s.lit, button), button, player, s)
  end

  def on_activate(player, %{creature_id: @panel}, kind, ctx) when kind in [:activate, :plain] do
    s = Context.state(ctx)
    field = s.field + 1
    Logger.info("[PrimalLock] #{Map.get(player, :name)} lowers the Teleport Field")

    # One round of looks at the pad, however often the panel is used while the field is down.
    looks = if s.down, do: [], else: [{:timer, :pad, @pad_check_ms, nil}]

    {[{:door, {:creature_id, @field}, :open}, {:timer, :field_up, @field_ms, field}] ++ looks,
     %{s | field: field, down: true}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp pressed(:lit, _button, _player, _s), do: :ok

  defp pressed(:wrong, button, player, s) do
    Logger.info(
      "[PrimalLock] #{Map.get(player, :name)} presses #{button}: wrong, #{s.lit} lights go out"
    )

    {out(), %{s | lit: 0, press: s.press + 1}}
  end

  defp pressed(:right, button, player, s) do
    press = s.press + 1

    Logger.info(
      "[PrimalLock] #{Map.get(player, :name)} presses #{button}: right (#{s.lit + 1} of 4)"
    )

    {[lit(button), {:timer, :idle, @idle_ms, press}], %{s | lit: s.lit + 1, press: press}}
  end

  defp pressed(:open, button, player, s) do
    press = s.press + 1
    Logger.info("[PrimalLock] #{Map.get(player, :name)} presses #{button}: the door opens")

    {[lit(button), {:door, {:creature_id, @door}, :open}, {:timer, :shut, @open_ms, press}],
     %{s | lit: s.lit + 1, press: press, open: true}}
  end

  @impl true
  # Only the lock's latest press counts: an earlier timer finds a newer one and does nothing.
  def on_timer(:idle, press, ctx) do
    s = Context.state(ctx)
    if s.press == press, do: {out(), %{s | lit: 0}}, else: :ok
  end

  def on_timer(:shut, press, ctx) do
    s = Context.state(ctx)

    if s.press == press do
      {[{:door, {:creature_id, @door}, :close} | out()],
       %{s | order: Enum.shuffle(@buttons), lit: 0, open: false}}
    else
      :ok
    end
  end

  def on_timer(:field_up, field, ctx) do
    s = Context.state(ctx)

    if s.field == field,
      do: {[{:door, {:creature_id, @field}, :close}], %{s | down: false, on_pad: MapSet.new()}},
      else: :ok
  end

  def on_timer(:pad, _data, ctx) do
    s = Context.state(ctx)

    if s.down do
      on_pad =
        for player <- Context.players_in_range(ctx, @pad_at, @pad_range),
            into: MapSet.new(),
            do: player.guid

      # Once for each step onto it, not again while the move is under way.
      back =
        for guid <- MapSet.difference(on_pad, s.on_pad),
            do: {:teleport, guid, {:world_location, @back_at}}

      {back ++ [{:timer, :pad, @pad_check_ms, nil}], %{s | on_pad: on_pad}}
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp lit(button) do
    {creature, at} = light(button)
    {:spawn, creature, at, %{tag: :light, keep_height: true}}
  end

  defp out, do: [{:despawn, {:spawned, :light}}]

  defp done?(ctx, player) do
    case ctx.z.player_info[player] do
      %{} = info ->
        view = info |> PlayerPaths.unit_view() |> Map.put_new(:path_missions, %{})
        Prerequisite.met?(@done, view)

      _ ->
        false
    end
  end
end
