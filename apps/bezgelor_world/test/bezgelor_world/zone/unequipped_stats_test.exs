defmodule BezgelorWorld.Zone.UnequippedStatsTest do
  @moduledoc """
  The character sheet after the last item with a stat is taken off (GitHub #4914: armor, critical hit, critical hit
  severity and strikethrough kept the item's value until the next login).

  The client keeps what it was last sent of a property that an update leaves out, so the update after a change of
  equipment has to name what the equipment no longer gives, at the property's default.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.ItemProperties
  alias BezgelorWorld.Spell.PlayerProperties

  # UnitProperty2: Strikethrough, Critical Hit and Critical Hit Severity Rating, Armor.
  @strikethrough 32
  @critical_hit 34
  @armor 42
  @critical_severity 47

  # Builder's Protoplate Greaves: critical hit and its severity.
  @greaves %{item_id: 7_386, slot: 1}
  # Ceremonial Thayd Epaulets: critical hit severity and strikethrough.
  @epaulets %{item_id: 20_416, slot: 3}

  @warrior 1
  @level 16

  setup do
    {world, instance} = zone = start_zone()

    guid =
      enter(zone, connection(), character: [class: @warrior, level: @level, equipped: []])

    {:ok, zone: zone, guid: guid, via: Instance.via_tuple(world, instance)}
  end

  # The player wears `items` from now on; what its client is told of its properties.
  defp wear(ctx, items) do
    sent_to(ctx)
    :sys.replace_state(ctx.via, &put_in(&1.player_info[ctx.guid].character.equipped, items))
    Instance.refresh_equipment(ctx.zone, ctx.guid)
    sent_to(ctx)
  end

  # The properties of every full update up to here: `%{property => value}`, the last one counting.
  defp sent_to(%{zone: zone, guid: guid}) do
    for {:server_entity_properties_update, <<^guid::little-32, count, rest::binary>>} <-
          packets_so_far(zone, guid),
        count > 2,
        <<property, _base::little-float-32, value::little-float-32 <- rest>>,
        into: %{},
        do: {property, value}
  end

  defp given(%{item_id: id}), do: ItemProperties.properties(id)

  test "the last item with a stat comes off: each of its stats goes back to nothing", ctx do
    worn = wear(ctx, [@greaves])

    for property <- [@critical_hit, @critical_severity, @armor] do
      assert given(@greaves)[property] > 0
      assert_in_delta worn[property], given(@greaves)[property], 0.01
    end

    bare = wear(ctx, [])
    for property <- [@critical_hit, @critical_severity, @armor], do: assert(bare[property] == 0.0)

    # And what the class and level give stays.
    base = PlayerProperties.base(@warrior, @level)
    for property <- [7, 35, 36], do: assert_in_delta(bare[property], base[property], 0.01)
  end

  test "a stat another item still gives keeps that item's part", ctx do
    both = wear(ctx, [@greaves, @epaulets])
    assert both[@strikethrough] > 0

    left = wear(ctx, [@greaves])
    assert left[@strikethrough] == 0.0

    for property <- [@critical_hit, @critical_severity, @armor],
        do: assert_in_delta(left[property], given(@greaves)[property], 0.01)

    assert left[@critical_severity] < both[@critical_severity]
  end
end
