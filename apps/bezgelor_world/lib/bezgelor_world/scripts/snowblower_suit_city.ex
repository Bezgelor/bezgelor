defmodule BezgelorWorld.Scripts.SnowblowerSuitCity do
  @moduledoc """
  The power suits of Snowblower Stoppage (Quest2 10034 Illium, 10035 Thayd) belong to the city's quest and stay there:
  a suit comes off when its wearer leaves the city (GitHub #3059).

  The city is the whole of it, WorldZone 2191 "Illium" on world 22 and 122 "Thayd" on world 51, with every zone inside:
  the way from the suit's stand to the Snowblowers, and the Snowblowers' places, are all in it.

  A suit is meant to come off somebody who stands: once the wearer is out, the script looks every half second, and the
  suit goes when three looks find them on the ground, or somewhere else at the height of the look before (a floor over
  the terrain), with none between that finds them neither. A look that finds them in the very same place off the ground
  tells nothing, since a client sends nothing while its player does not move and nothing when its line hangs: it does
  not count. On a taxi nobody stands. A long level glide looks like a floor. Whoever is back in the city by then keeps
  it. To another world no suit goes along (`Spell.CarriedBuffs`: its aura is not persistent).

  Whoever comes back puts the suit on again at its stand, which the quest's own optional step says ("Re-equip the
  Snowblower Power Suit ... if it's removed", QuestObjective 19133 and 21155): `Zone.PlayerQuests.unit_usable?/3` keeps the
  stand in view until the quest's work is done.

  Designed: docs/design/designed-values.md, "Snowblower Stoppage's suits". The suit's other ends are
  `BezgelorWorld.Scripts.SnowblowerSuit` (its button) and `BezgelorWorld.Scripts.SnowblowerSuitOff` (the quest's).
  """
  use BezgelorWorld.Script, map: [22, 51]

  alias BezgelorData.{Store, Terrain}
  alias BezgelorWorld.Script.Context

  @suits [80_397, 83_529]
  # The city's WorldZone by world: Illium, Thayd.
  @city %{22 => 2191, 51 => 122}

  # Designed: how often the script looks at a wearer who is out of the city, and the looks that must find them standing.
  @look_ms 500
  @looks 3
  # Metres from the terrain, and metres of height since the look before (a floor over the terrain), that are standing.
  @ground_m 2.0
  @level_m 0.5

  @impl true
  def on_enter_zone(%{guid: guid}, world_zone_id, ctx)
      when is_integer(world_zone_id) and world_zone_id > 0 do
    cond do
      in_city?(ctx.world_id, world_zone_id) -> [{:cancel_timer, {:outside, guid}}]
      worn(ctx, guid) == [] -> :ok
      true -> look_again(guid, nil, 0)
    end
  end

  # (0: the client has no zone to tell.)
  def on_enter_zone(_player, _world_zone_id, _ctx), do: :ok

  @impl true
  def on_timer({:outside, guid}, {last, standing}, ctx) do
    with [_ | _] = suits <- worn(ctx, guid),
         %{position: {_x, _y, _z} = position} <- player(ctx, guid) do
      standing =
        cond do
          Context.riding(ctx, guid) != nil -> 0
          on_ground?(ctx.world_id, position) -> standing + 1
          position == last -> standing
          level?(position, last) -> standing + 1
          true -> 0
        end

      if standing >= @looks,
        do: for(suit <- suits, do: {:remove_aura, guid, suit}),
        else: look_again(guid, position, standing)
    else
      _ -> :ok
    end
  end

  defp look_again(guid, position, standing),
    do: [{:timer, {:outside, guid}, @look_ms, {position, standing}}]

  defp worn(ctx, guid), do: Enum.filter(@suits, &Context.has_aura?(ctx, guid, &1))

  defp on_ground?(world_id, {x, y, z}) do
    ground = Terrain.height_at(world_id, x, z)
    is_number(ground) and abs(y - ground) <= @ground_m
  end

  defp level?({_x, y, _z}, {_last_x, last_y, _last_z}), do: abs(y - last_y) <= @level_m
  defp level?(_position, nil), do: false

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
