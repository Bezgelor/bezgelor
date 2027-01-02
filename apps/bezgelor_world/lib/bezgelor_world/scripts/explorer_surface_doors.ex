defmodule BezgelorWorld.Scripts.ExplorerSurfaceDoors do
  @moduledoc """
  The Explorer doors an Explorer opens in place: the cracked floors ("Unstable Ground") of the Lost Caverns in
  Deradune (mission 897, "EXPLORATION: The Lost Caverns"). Player report: the cracked stone floor of Deadwind Hollow
  cannot be opened.

  The client's PathExplorerDoorEntrance table gives each Explorer door entrance a door type. For a surface entrance
  of type 2, WildStar64.exe 0x140722830 offers the ExplorerDoor click (InteractionType 2) to an Explorer only while
  the unit stands shut (StandState State0) or has no stand state; type 1 entrances are offered whatever their state.
  So a type 2 entrance is a door the Explorer opens. Four rows have a type 2 surface entrance that is a Door unit
  (Creature2 CreationTypeEnum 4), all four floors of the Lost Caverns: 23263, 23715, 23716 and 23717 (rows 24, 38, 39
  and 40), captured as object spawns of entity type 4 on map props. Their Creature2 rows carry no activate spell and
  `prerequisiteIdAnimState` 2967 (the Explorer path). `Zone.Creatures` spawns them shut (`@scripted_doors`) and this
  script opens a floor when an Explorer uses it (`{:door, :self, :open}`, StandState State1, as NexusForever's
  `DoorEntity`). The use also counts for the door mission (`Path.Explorer.door_targets/1`). Another path's use does
  nothing: the client offers them no click.

  An open floor lets anyone nearby fall in. In the client's map each floor covers a shaft with a closed bottom, so
  each shaft carries the player on into the caverns, beside one of their exits (`eldan_teleporters.json`,
  `cr<floor>-shaft:down`; GitHub #2915).

  Designed (docs/design/designed-values.md, "The Lost Caverns floors"): how long a floor stays open is our choice
  (`open_ms/0`, 60 seconds, renewed by every use, as the Explorer Door of First Strike Mine), then it shuts and an
  Explorer opens it again the same way. Logs `[ExplorerFloor]`.
  """
  use BezgelorWorld.Script, creature: [23_263, 23_715, 23_716, 23_717]

  require Logger

  alias BezgelorWorld.Script.Context

  @explorer 3
  @open_ms 60_000

  @doc "How long a floor stays open after an Explorer uses it (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(%{path: @explorer} = player, unit, kind, ctx)
      when kind in [:plain, :activate] do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info(
      "[ExplorerFloor] #{Map.get(player, :name)} opens #{Map.get(unit, :creature_id)} (use #{uses})"
    )

    {[{:door, :self, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use closes the floor: an earlier timer finds a newer use and does nothing.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses, do: [{:door, :self, :close}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
