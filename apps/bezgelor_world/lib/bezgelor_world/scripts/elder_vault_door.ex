defmodule BezgelorWorld.Scripts.ElderVaultDoor do
  @moduledoc """
  The Star-Comm Station Door of Levian Bay's Elder Vault ("SURVEILLANCE: Hacking the Grid", Explorer vista 1340).
  Player report 2515: the mission could not be done.

  The door (Creature2 48216, "Star-Comm Station Door - Levian Bay - Act 2 - m1340 - Explorer Vista") is in the
  captured data as an object spawn of entity type 4 on map prop 2675 of the layout STR_Exolab_010 (the client's
  PRP_Door_IrisEldanMicro_000), on the upper floor halfway between the top of the platform's ride (Spline2 14767,
  `Zone.Lifts`) and the vista (WorldLocation2 20055). `Zone.Creatures` spawns it shut (`@scripted_doors`) and this
  script opens it when the Platform Control Panel (48259) is used, the panel that also sends the platform up.

  It also opens by itself for a player who walks up to it from the lab behind it, and a player who goes through the
  open door gets "Eldan Secret: Levian Bay" (Achievement 3507, "Learn the Eldan secret in Star-Comm Station's locked
  lab"). Both are seen in a video of retail of 2014 (youtube.com/watch?v=hZ324KRaNMk, 2:00 to 2:05): the door opens as
  the player comes up to it from inside, and the achievement comes in the doorway. The achievement's type (65) has an
  objectId that no client table explains, so the script awards it.

  Designed (docs/design/designed-values.md, "Lifts: the Elder Vault's platform"): nothing in the data says what
  opened the door; the panel's activate spell (Spell4 46659) is an Activate, SetBusy rows and a RavelSignal at 34 s
  for retail's script. That the panel opens it follows the Explorer Door and the Botcave door; how long it stays
  open is their chosen time (`open_ms/0`, 60 seconds, renewed by every use). How near the player has to come from
  inside (`near/0`) and how near the middle of the doorway the achievement comes (`doorway/0`) are read off the video
  by eye. The door does not shut on a player who still stands by it inside. That it stays shut for a player who comes
  up to it from the platform is the panel's rule as before; the video does not show that side. Logs
  `[ElderVaultDoor]`.
  """
  use BezgelorWorld.Script, map: [1387]

  require Logger

  alias BezgelorWorld.Script.Context

  @panel 48_259
  @door 48_216
  @open_ms 60_000

  @secret 3_507
  @near 8.0
  @doorway 2.5
  # The door unit stands this far under the floor of its doorway.
  @floor 3.0

  @doc "How long the door stays open after the panel is used (ms)."
  def open_ms, do: @open_ms

  @doc "How near the door a player inside has to come for it to open (m)."
  def near, do: @near

  @doc "How near the middle of the open doorway a player gets the achievement (m)."
  def doorway, do: @doorway

  @doc "How far over the door unit the floor of its doorway is (m)."
  def floor_height, do: @floor

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0, open?: false}}

  @impl true
  def on_activate(player, %{creature_id: @panel}, _kind, ctx),
    do: open(ctx, "#{Map.get(player, :name)} uses the Platform Control Panel")

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_signal(:near_door, %{guid: guid, position: at}, ctx) do
    if inside?(ctx, at), do: open(ctx, "player #{guid} comes up to it from inside"), else: :ok
  end

  def on_signal(:in_doorway, %{guid: guid}, ctx) do
    if Context.state(ctx).open?, do: [{:award, guid, @secret}], else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # Only the latest use shuts the door, and not on a player who stands by it inside.
  @impl true
  def on_timer(:close, uses, ctx) do
    s = Context.state(ctx)

    cond do
      s.uses != uses -> :ok
      waiting_inside?(ctx) -> [{:timer, :close, @open_ms, uses}]
      true -> {[{:door, {:creature_id, @door}, :close}], %{s | open?: false}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp open(ctx, why) do
    s = Context.state(ctx)
    uses = s.uses + 1
    Logger.info("[ElderVaultDoor] the Star-Comm Station Door opens: #{why} (use #{uses})")

    {[{:door, {:creature_id, @door}, :open}, {:timer, :close, @open_ms, uses}],
     %{s | uses: uses, open?: true}}
  end

  defp waiting_inside?(ctx) do
    Enum.any?(Context.creatures(ctx, @door), fn %{position: {x, y, z}} ->
      ctx
      |> Context.players_in_range({x, y + @floor, z}, @near)
      |> Enum.any?(&inside?(ctx, &1.position))
    end)
  end

  # The lab is on the door's side of lower z, the top of the platform's ride on the other.
  defp inside?(ctx, {_, _, z}),
    do: Enum.any?(Context.creatures(ctx, @door), fn %{position: {_, _, door_z}} -> z < door_z end)
end

defmodule BezgelorWorld.Scripts.ElderVaultDoor.Near do
  @moduledoc "A player comes up to the Star-Comm Station Door (`ElderVaultDoor`)."
  use BezgelorWorld.Script,
    creature: 48_216,
    range: BezgelorWorld.Scripts.ElderVaultDoor.near(),
    range_height: BezgelorWorld.Scripts.ElderVaultDoor.floor_height()

  @impl true
  def on_enter_range(player, _ctx),
    do: [{:signal, :map, :near_door, Map.take(player, [:guid, :position])}]
end

defmodule BezgelorWorld.Scripts.ElderVaultDoor.Doorway do
  @moduledoc "A player stands in the doorway of the Star-Comm Station Door (`ElderVaultDoor`)."
  use BezgelorWorld.Script,
    creature: 48_216,
    range: BezgelorWorld.Scripts.ElderVaultDoor.doorway(),
    range_height: BezgelorWorld.Scripts.ElderVaultDoor.floor_height(),
    sweep: true

  @impl true
  def on_enter_range(player, _ctx),
    do: [{:signal, :map, :in_doorway, Map.take(player, [:guid, :position])}]
end
