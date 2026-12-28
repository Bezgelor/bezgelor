defmodule BezgelorWorld.Travel.ArrivalZoneTest do
  @moduledoc """
  The zone a player arrives in, in a world the server has no zone map for (the instances): the instance start's
  WorldLocation2 zone goes with the teleport, and the zone the client reports while the world loads (when the
  session has no world yet) is kept for the world entry (`BezgelorProtocol.WorldZone.arrived/2`) instead of being
  dropped. The end-to-end case is test/e2e/expedition_entry_session_test.exs.

  The zone the client names in ClientEnteredWorld is entered as well (`BezgelorProtocol.WorldZone.client_entered/2`):
  the client sends no ClientZoneChange for it. The end-to-end case is test/e2e/farside_arrival_session_test.exs.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorProtocol.{ClientMessages, WorldZone}
  alias BezgelorWorld.Instances

  # Fragment Zero (world 3180) has no zone map; its start (WorldLocation2 48725) is in zone 4619.
  @fragment_zero 3180

  # Farside: an open world without a zone map. 1491 is Touchdown Site Bravo.
  @farside 1421
  @touchdown_site_bravo 1491

  defp loading_state(zone_id) do
    # A teleport's map entry: the destination zone is known, the session has no world until the entry.
    %{session_data: %{world_id: nil, zone_id: zone_id, entity_guid: nil, character_name: "Probe"}}
  end

  defp entered_state(state), do: update_in(state.session_data, &Map.put(&1, :world_id, @fragment_zero))

  test "a report made while the world loads is kept, and the world entry enters that zone" do
    state = quiet(fn -> WorldZone.reported(loading_state(0), 0, 4619) end)
    assert state.session_data.zone_reported_while_loading == 4619

    state = quiet(fn -> WorldZone.arrived(entered_state(state), 0) end)
    assert state.session_data.zone_id == 4619
    refute Map.has_key?(state.session_data, :zone_reported_while_loading)
  end

  test "the teleport's own zone comes first, and a report of zone 0 is not kept" do
    state = quiet(fn -> WorldZone.reported(loading_state(4620), 4620, 0) end)
    refute Map.has_key?(state.session_data, :zone_reported_while_loading)

    state = quiet(fn -> WorldZone.arrived(entered_state(state), 4619) end)
    assert state.session_data.zone_id == 4619
  end

  test "no zone and no report: nothing is entered" do
    state = entered_state(loading_state(0))
    assert WorldZone.arrived(state, 0).session_data.zone_id == 0
  end

  describe "the zone of ClientEnteredWorld" do
    test "a teleport to coordinates (zone 0) enters it, and the same zone reported later enters nothing" do
      state = client_arrival(0, @touchdown_site_bravo)
      assert state.session_data.zone_id == @touchdown_site_bravo
      assert state.session_data.entered_at_entry == true
      refute Map.has_key?(state.session_data, :client_arrival_zone)

      # What the client sends after a teleport within the world: the zone it has, twice.
      state = put_in(state.session_data.entered_at_entry, false)

      again =
        quiet(fn -> WorldZone.reported(state, @touchdown_site_bravo, @touchdown_site_bravo) end)

      assert again.session_data.zone_id == @touchdown_site_bravo
      assert again.session_data.entered_at_entry == false
    end

    test "it follows the zone the server had, when that is another one (a wake at a Holo-Crypt)" do
      state = client_arrival(1490, @touchdown_site_bravo)
      assert state.session_data.zone_id == @touchdown_site_bravo
      assert state.session_data.previous_zone_id == 1490
    end

    test "the zone the server entered already is not entered twice" do
      state = client_arrival(@touchdown_site_bravo, @touchdown_site_bravo)
      assert state.session_data.zone_id == @touchdown_site_bravo
      # Only a second entry would name the zone before it.
      refute Map.has_key?(state.session_data, :previous_zone_id)
    end

    test "zone 0 or no body: the server's own zone stays, and an earlier value does not linger" do
      for payload <- [ClientMessages.entered_world(0), <<>>] do
        state = WorldZone.client_entered(loading_state(1490), ClientMessages.entered_world(1491))
        assert state.session_data.client_arrival_zone == 1491
        state = WorldZone.client_entered(state, payload)
        refute Map.has_key?(state.session_data, :client_arrival_zone)
        state = quiet(fn -> WorldZone.arrived(on_farside(state), 1490) end)
        assert state.session_data.zone_id == 1490
      end
    end

    test "a world the server has a zone map for keeps its own rules" do
      # Northern Wilds (426) with the client's zone from elsewhere: the map decides (`moved/2`).
      state = WorldZone.client_entered(loading_state(647), ClientMessages.entered_world(1491))
      state = update_in(state.session_data, &Map.put(&1, :world_id, 426))

      if WorldZone.server?(state.session_data) do
        state = quiet(fn -> WorldZone.arrived(state, 647) end)
        assert state.session_data.zone_id == 647
        refute Map.has_key?(state.session_data, :client_arrival_zone)
      end
    end
  end

  test "the entrance of an instance carries the zone of its start's WorldLocation2" do
    assert {:ok, location} = Instances.destination(%{character_id: 990_001}, %{world_id: @fragment_zero, position: :entrance})
    assert location.zone_id == 4619
    for i <- Instances.list(), i.world_id == @fragment_zero, do: Instances.force_reset(i.key)
  end

  # A world entry on Farside: the server's zone, and the one the client names.
  defp client_arrival(server_zone, client_zone) do
    quiet(fn ->
      loading_state(server_zone)
      |> WorldZone.client_entered(ClientMessages.entered_world(client_zone))
      |> on_farside()
      |> WorldZone.arrived(server_zone)
    end)
  end

  defp on_farside(state), do: update_in(state.session_data, &Map.put(&1, :world_id, @farside))

  defp quiet(fun) do
    {result, _log} = with_log(fun)
    result
  end
end
