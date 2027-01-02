defmodule BezgelorWorld.Scripts.ElderVaultDoor do
  @moduledoc """
  The Star-Comm Station Door of Levian Bay's Elder Vault ("SURVEILLANCE: Hacking the Grid", Explorer vista 1340).
  Player report 2515: the mission could not be done.

  The door (Creature2 48216, "Star-Comm Station Door - Levian Bay - Act 2 - m1340 - Explorer Vista") is in the
  captured data as an object spawn of entity type 4 on map prop 2675 of the layout STR_Exolab_010 (the client's
  PRP_Door_IrisEldanMicro_000), on the upper floor halfway between the top of the platform's ride (Spline2 14767,
  `Zone.Lifts`) and the vista (WorldLocation2 20055). `Zone.Creatures` spawns it shut (`@scripted_doors`) and this
  script opens it when the Platform Control Panel (48259) is used, the panel that also sends the platform up.

  Designed (docs/design/designed-values.md, "Lifts: the Elder Vault's platform"): nothing in the data says what
  opened the door; the panel's activate spell (Spell4 46659) is an Activate, SetBusy rows and a RavelSignal at 34 s
  for retail's script. That the panel opens it follows the Explorer Door and the Botcave door; how long it stays
  open is their chosen time (`open_ms/0`, 60 seconds, renewed by every use). Logs `[ElderVaultDoor]`.

  ## The way out

  With the door shut again the vista's room has no other way out on foot (GitHub #4165). The Eldan Teleportation Panel
  in it (Creature2 26670) is that way: a second one stands on a ledge over the vault's hall, and the client has a
  WorldLocation2 in front of each, 20060 in the room and 20059 on the ledge. Using one brings the player to the
  other's. From the ledge a player steps down into the hall. Nothing in the client says where a panel leads (its spell,
  35764, is an Activate alone), so that the two are a pair is our reading.
  """
  use BezgelorWorld.Script, map: [1387]

  require Logger

  alias BezgelorWorld.Script.Context

  @panel 48_259
  @door 48_216
  @open_ms 60_000

  @teleport_panel 26_670
  # In front of the panel in the vista's room, and of the one on the ledge.
  @room 20_060
  @ledge 20_059
  # The room's panel stands at y -1305.6, the ledge's at -1311.5.
  @between -1308.5

  @doc "How long the door stays open after the panel is used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(player, %{creature_id: @panel}, _kind, ctx) do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info(
      "[ElderVaultDoor] #{Map.get(player, :name)} opens the Star-Comm Station Door (use #{uses})"
    )

    {[{:door, {:creature_id, @door}, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(player, %{creature_id: @teleport_panel, position: {_x, y, _z}}, _kind, _ctx) do
    to = if y > @between, do: @ledge, else: @room

    Logger.info(
      "[ElderVaultDoor] #{Map.get(player, :name)} takes the teleportation panel to #{to}"
    )

    [{:teleport, player.guid, {:world_location, to}}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use shuts the door.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses,
      do: [{:door, {:creature_id, @door}, :close}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
