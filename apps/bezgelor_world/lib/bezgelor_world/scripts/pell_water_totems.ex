defmodule BezgelorWorld.Scripts.PellWaterTotems do
  @moduledoc """
  "Pell Water Totem Event" (public event 442, Ellevar; GitHub #371): "Activate the Pell Water Totems using Elemental
  Water", eight of them, in the Larallen Highlands beside Stormseeker Village.

  The client's tables name every part of it (Ellevar Tract 1, "Scientist Raw Scan"):

    * **The spring.** A Scientist's scanbot scans a Primal Water Spring (47623, `Path.LoreScans`). The scan's own spell
      (46099, "Creates Primal Water Ball", 2 s) brings a ball of water to the spring (47624).
    * **The ball.** Who comes to it gets Primal Water Infusion (46035): for two minutes a bar holds "Throw Primal Water
      Ball" (46063). So a scientist's friends can carry water too.
    * **The throw.** At a friend or a foe it does what its own rows say. At a Pell Water Totem it casts 46292, whose only
      row is a signal to the server's script: the totem has its water, and the step counts it, once per totem.

  Designed (docs/design/designed-values.md, "Pell Water Totem Event"): how long a ball stays and how near one has to
  come; that a throw uses the infusion up, as the Defile's does (`Scripts.PrimalInfusions`), but not one at a totem that
  has its water; where the event starts.
  """
  @infusion 46_035
  @throw 46_063
  @totem 47_991
  @ball 47_624

  @doc "Primal Water Infusion, which holds the throw."
  def infusion, do: @infusion

  @doc "Throw Primal Water Ball."
  def throw_spell, do: @throw

  @doc "The Pell Water Totem (Creature2)."
  def totem, do: @totem

  @doc "The ball of water a scan brings (Creature2)."
  def ball, do: @ball

  defmodule Spring do
    @moduledoc "A Primal Water Spring: a scan brings a ball of water (`BezgelorWorld.Scripts.PellWaterTotems`)."
    use BezgelorWorld.Script, creature: [47_623], name: "PellWaterTotems.Spring"

    alias BezgelorWorld.Scripts.PellWaterTotems

    # The cast time of the scan's own spell (46099).
    @comes_ms 2_000

    @impl true
    def on_activate(_player, _unit, :scan, _ctx), do: [{:timer, :ball, @comes_ms}]
    def on_activate(_player, _unit, _kind, _ctx), do: :ok

    # (A new ball takes the old one's place, so whoever stands there gets its water as well.)
    @impl true
    def on_timer(:ball, _data, _ctx),
      do: [
        {:despawn, {:spawned, :ball}},
        {:spawn, PellWaterTotems.ball(), :self, %{tag: :ball, keep_height: true}}
      ]
  end

  defmodule Ball do
    @moduledoc "The ball of water at a spring (`BezgelorWorld.Scripts.PellWaterTotems`)."
    use BezgelorWorld.Script, creature: [47_624], range: 4.0, name: "PellWaterTotems.Ball"

    alias BezgelorWorld.Scripts.PellWaterTotems

    @stays_ms 60_000

    @impl true
    def on_add_to_map(_ctx), do: [{:timer, :gone, @stays_ms}]

    @impl true
    def on_enter_range(%{guid: player}, _ctx),
      do: [{:apply_aura, player, PellWaterTotems.infusion()}]

    @impl true
    def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  end

  defmodule Throw do
    @moduledoc "The throw of a ball of water (`BezgelorWorld.Scripts.PellWaterTotems`)."
    use BezgelorWorld.Script, spell: [46_063], name: "PellWaterTotems.Throw"

    alias BezgelorWorld.Script.Context
    alias BezgelorWorld.Scripts.PellWaterTotems

    # A throw that hit nobody keeps the water, and what one at a totem does is the event's to say.
    @impl true
    def on_cast(_player, _spell, [], _ctx), do: :ok

    def on_cast(player, _spell, targets, ctx) do
      case Enum.find(targets, &totem?(ctx, &1)) do
        nil -> [{:remove_aura, player, PellWaterTotems.infusion()}]
        totem -> [{:signal, {:public_event, 442}, :thrown, %{player: player, totem: totem}}]
      end
    end

    defp totem?(ctx, guid),
      do: match?(%{creature_id: 47_991}, Context.creature(ctx, guid))
  end

  defmodule Event do
    @moduledoc "The course of public event 442 (`BezgelorWorld.Scripts.PellWaterTotems`)."
    use BezgelorWorld.Script, public_event: 442, name: "PellWaterTotems.Event"

    alias BezgelorProtocol.Packets.World.ServerPublicEventUnitUpdate
    alias BezgelorWorld.Scripts.PellWaterTotems
    alias BezgelorWorld.Zone.PublicEvents

    @event 442
    @totems 1729

    # PublicEventOperationType RemoveFromObjective: the client takes the step's marker off the unit.
    @remove_from_objective 3

    # The state: the totems that have their water.
    @impl true
    def on_load(_ctx), do: {[], MapSet.new()}

    @impl true
    def on_signal(:thrown, %{player: player, totem: totem}, ctx) do
      watered = state(ctx)

      if open?(ctx) and not MapSet.member?(watered, totem) do
        {[
           {:remove_aura, player, PellWaterTotems.infusion()},
           {:public_event, :advance, @event, {@totems, 1, player}}
         ] ++ unmark(ctx, totem), MapSet.put(watered, totem)}
      else
        :ok
      end
    end

    def on_signal(_name, _data, _ctx), do: :ok

    # The table counts the step as a challenge, which ends no event by itself; there is no other step.
    @impl true
    def on_objective_status(@totems, _count, ctx) do
      if match?(%{objectives: %{@totems => %{status: :succeeded}}}, event(ctx)),
        do: [{:public_event, :complete, @event, :success}],
        else: :ok
    end

    def on_objective_status(_objective, _count, _ctx), do: :ok

    defp unmark(ctx, totem) do
      packet = %ServerPublicEventUnitUpdate{
        unit_id: totem,
        object_id: @totems,
        operation: @remove_from_objective
      }

      for member <- Map.keys(event(ctx).members), do: {:packet, member, packet}
    end

    defp open?(ctx), do: match?(%{objectives: %{@totems => %{status: :active}}}, event(ctx))

    defp event(ctx), do: PublicEvents.get(ctx.z).events[@event]
  end
end
