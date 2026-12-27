defmodule BezgelorWorld.Zone.CrashedShipRefrigeratorsTest do
  @moduledoc """
  "Refrigerator Raiders" (Exile 8848, Dominion 8025): a Corrupted Fridgelet comes out of an opened refrigerator
  (`BezgelorWorld.Scripts.CrashedShipRefrigerators`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.CrashedShipRefrigerators
  alias BezgelorWorld.Zone.ClientSideInteractions

  # (The refrigerator's activate spell, 51348, reaches 2 m.)
  for {quest, unit, content, faction, at} <- [
        {8848, 51_176, 51_319, 167, {1769.2, -1426.0, -4396.4}},
        {8025, 50_989, 51_030, 166, {1269.2, -1426.0, -4396.4}}
      ] do
    test "#{quest}: opening a refrigerator brings one Fridgelet, before it" do
      quest = unquote(quest)
      at = unquote(Macro.escape(at))
      id = 78_100 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0, 0, 0], reset: nil})

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 869_000 + System.unique_integer([:positive]),
          scripts: [{:map, 1061, CrashedShipRefrigerators, nil}]
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          character: [level: 50, faction_id: unquote(faction), race: 1],
          health: 5_000_000
        )

      [refrigerator] = creatures_of(zone, unquote(unit), at, 6.0)
      # What is in it is out of view, and not to be taken, until it is open.
      [content] = creatures_of(zone, unquote(content), at, 6.0)
      shown? = fn -> not MapSet.member?(Instance.hidden_units(zone, guid), content.entity.guid) end
      assert eventually(fn -> not shown?.() end, 5_000)
      out = fn -> creatures_of(zone, CrashedShipRefrigerators.fridgelet(), at, 12.0) end
      assert out.() == []

      # Its spell opens a window of the client (ClientSideInteraction 940): the cast waits for the player to finish it.
      Instance.activate_unit(zone, guid, refrigerator.entity.guid, :cast, 1)
      <<cast_id::little-32, _::binary>> = await_packet(:server_spell_start)
      assert out.() == []
      for answer <- [:started, :succeeded],
          do: Instance.client_side_interaction(zone, guid, cast_id, ClientSideInteractions.code(answer))

      assert eventually(fn -> length(out.()) == 1 end, 10_000)
      assert eventually(shown?, 5_000)
      [fridgelet] = out.()
      assert_in_delta BezgelorWorld.Script.Context.distance(fridgelet.spawn_position, refrigerator.entity.position), 2.0, 1.0

      # Opened again at once, and again when its minute is over and the Fridgelet still lives: no second one.
      Instance.activate_unit(zone, guid, refrigerator.entity.guid, :plain)
      Process.sleep(1_500)
      trigger(zone, "CrashedShipRefrigerators", :on_timer, [{:again, refrigerator.entity.guid}, nil])
      Instance.activate_unit(zone, guid, refrigerator.entity.guid, :plain)
      Process.sleep(1_500)
      assert length(out.()) == 1

      # Beaten, the next opening brings the next one.
      Instance.damage_creature(zone, fridgelet.entity.guid, guid, 1_000_000_000)
      living = fn -> for u <- out.(), u.ai.state != :dead, do: u.entity.guid end
      assert eventually(fn -> living.() == [] end, 5_000)
      Instance.activate_unit(zone, guid, refrigerator.entity.guid, :plain)
      assert eventually(fn -> living.() != [] end, 5_000)
    end
  end
end
