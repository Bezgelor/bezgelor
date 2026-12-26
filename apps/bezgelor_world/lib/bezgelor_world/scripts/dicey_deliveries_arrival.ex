defmodule BezgelorWorld.Scripts.DiceyDeliveriesArrival do
  @moduledoc """
  A player who comes back to the city of Dicey Deliveries (Quest2 9758 Thayd, 9759 Illium; GitHub #3393)
  without the Delivery Worker's Uniform is told to put it on again.

  The uniform does not outlast a logout or a change of world (its aura is not persistent, as no suit's
  is), and its delivery bar goes with it, so a player back in the city stands there with the uniform's
  step done and nothing to deliver with. The uniforms stay in view while the quest is unfinished
  (`Zone.PlayerQuests.ride_kept?/4`), so putting one on again is all it takes; this script says so, once
  each time the player comes into the city.

  The city is the whole of it, WorldZone 122 "Thayd" on world 51 and 2191 "Illium" on world 22, with every
  zone inside it, as `BezgelorWorld.Scripts.SnowblowerSuitCity` reads it.

  Designed: the line and when it is said are ours (docs/design/designed-values.md, "Dicey Deliveries'
  bar"). The other ends of the uniform are `BezgelorWorld.Scripts.DiceyDeliveries` (its button) and
  `BezgelorWorld.Scripts.DiceyDeliveriesUniformOff` (the quest's).
  """
  use BezgelorWorld.Script, map: [22, 51]

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Script.Context

  @event "winterfest"
  # The city's WorldZone by world: Illium, Thayd.
  @city %{22 => 2191, 51 => 122}
  # The world's quest, the uniform its step promises, and the deliveries.
  @quest %{22 => 9759, 51 => 9758}
  @uniform %{22 => 76_588, 51 => 76_240}
  @accepted 1
  @deliveries_step 1
  @deliveries 8

  @back %{
    51 => "Put the Delivery Worker's Uniform on again in Shindig Hollow to go on delivering.",
    22 => "Put the Delivery Worker's Uniform on again in the Parade Grounds to go on delivering."
  }

  @impl true
  def on_enter_zone(%{guid: guid}, world_zone_id, ctx)
      when is_integer(world_zone_id) and world_zone_id > 0 do
    state = Context.state(ctx) || %{}

    if in_city?(ctx.world_id, world_zone_id) do
      if Map.has_key?(state, guid) do
        :ok
      else
        state = Map.put(state, guid, true)
        {if(needs_uniform?(ctx, guid), do: [line(guid, @back[ctx.world_id])], else: []), state}
      end
    else
      {[], Map.delete(state, guid)}
    end
  end

  # (0: the client has no zone to tell.)
  def on_enter_zone(_player, _world_zone_id, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx),
    do: {[], Map.delete(Context.state(ctx) || %{}, guid)}

  # Winterfest on, the quest at the deliveries, and the uniform not on.
  defp needs_uniform?(ctx, guid) do
    quest = @quest[ctx.world_id]

    LiveEvents.active?(@event) and
      Context.quest_state(ctx, guid, quest) == @accepted and
      (Enum.at(Context.quest_objectives(ctx, guid, quest) || [], 0) || 0) >= 1 and
      (Enum.at(Context.quest_objectives(ctx, guid, quest) || [], @deliveries_step) || 0) <
        @deliveries and
      not Context.has_aura?(ctx, guid, @uniform[ctx.world_id])
  end

  defp line(guid, text), do: {:packet, guid, ServerChat.system(text)}

  defp in_city?(world_id, world_zone_id), do: inside?(world_zone_id, @city[world_id], 16)

  # Is a WorldZone `city` itself, or in it (`parent_zone_id`)?
  defp inside?(city, city, _depth), do: true

  defp inside?(zone_id, city, depth) when is_integer(zone_id) and zone_id > 0 and depth > 0 do
    case Store.get(:zones, zone_id) do
      {:ok, zone} -> inside?(Map.get(zone, :parent_zone_id), city, depth - 1)
      _ -> false
    end
  end

  defp inside?(_zone_id, _city, _depth), do: false
end
