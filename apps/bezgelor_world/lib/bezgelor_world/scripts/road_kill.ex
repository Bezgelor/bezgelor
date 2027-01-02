defmodule BezgelorWorld.Scripts.RoadKill do
  @moduledoc """
  "Road Kill" (Quest2 5535 Exile, Genesis Installation; 5722 Dominion, Inception's Hold; Whitevale): the Corpse Rider
  hoverbikes. `BezgelorWorld.Zone.RunOver` says what they run over; this script puts
  the rider under the bike's aura, whose telegraph is the circle under it, and keeps them in the quest's area.

  Three recordings of the retail quest show the border: as the rider leaves the subzone a panel says "You're leaving the
  quest area and will be dismounted!", three seconds later it counts 3, 2, 1, and a second after that the rider is on
  foot. Each part comes only if the rider is outside at that moment; a rider who is back for one of them hears no more
  of that count, and one who leaves again starts another beside it.
  docs/design/designed-values.md, "Road Kill (5535, 5722) and Road Rage (263)".
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.RunOver

  @warning 520_036
  @warning_ms 3_000
  # After the warning, in the order they come: {LocalizedText, how long until the next}.
  @count [{520_035, 1_000}, {520_034, 1_000}, {520_033, 1_000}]

  # The player rides the bike by now (`Zone.Instance` `ride_parked/3`).
  @impl true
  def on_activate(%{guid: player}, %{creature_id: creature}, kind, ctx)
      when kind in [:activate, :plain] do
    aura = RunOver.aura(creature)

    if aura != nil and Context.mounted(ctx, player) == creature,
      do: [{:apply_aura, player, aura}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # (`Context.world_zone/2` is still the zone the player comes from.)
  @impl true
  def on_enter_zone(%{guid: player}, world_zone, ctx) do
    vehicle = Context.mounted(ctx, player)
    area = RunOver.area(vehicle)

    if area != nil and world_zone != area and Context.world_zone(ctx, player) == area do
      ride = Context.mount_guid(ctx, player, vehicle)

      [
        panel(player, @warning, @warning_ms),
        {:timer, {:leaving, player, make_ref()}, @warning_ms, {ride, @count}}
      ]
    else
      :ok
    end
  end

  @impl true
  def on_timer({:leaving, player, _} = name, {ride, count}, ctx) do
    vehicle = Context.mounted(ctx, player)

    cond do
      not RunOver.vehicle?(vehicle) or Context.mount_guid(ctx, player, vehicle) != ride -> :ok
      Context.world_zone(ctx, player) == RunOver.area(vehicle) -> :ok
      true -> leaving(name, player, ride, count)
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp leaving(_name, player, _ride, []), do: [{:dismount, player}]

  defp leaving(name, player, ride, [{text, ms} | rest]),
    do: [panel(player, text, ms), {:timer, name, ms, {ride, rest}}]

  defp panel(player, text, ms),
    do: {:packet, player, ServerStoryPanelCustomShow.new(:urgent, text, duration_ms: ms)}

  defmodule Turbocharge do
    @moduledoc """
    What retail's script did with the signal of Turbocharge 30761 (RavelSignal 12186, 300 ms after the cast, to the units of
    its area): the bike runs them over (`BezgelorWorld.Zone.RunOver.hit/5`).
    """
    use BezgelorWorld.Script, spell: 30_761

    @impl true
    def on_area_signal(rider, _spell4_id, signals, _ctx), do: [{:run_over, rider, Enum.map(signals, &elem(&1, 0))}]
  end
end
