defmodule BezgelorWorld.BugReport.LogNamesThePlayerTest do
  @moduledoc """
  A zone works for all its players, and a bug report keeps the lines that carry its reporter's id: each press
  belongs to the player who pressed, and a player's request leaves no name on the zone's later lines.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ClientNonSpellActionSetChanges
  alias BezgelorWorld.BugReport.LogBuffer
  alias BezgelorWorld.LogPlayer

  require Logger

  @tank 31_125
  @not_here 4_000_000_001

  defmodule Tank do
    use BezgelorWorld.Script, name: "LogNamesTank"

    @impl true
    def on_load(_ctx), do: [{:spawn, 31_125, {2.0, 0.0, 0.0}, %{entity_type: 10, faction: 219, level: 6}}]
  end

  # The tests log warnings only; the presses are info lines of the zone.
  setup do
    Logger.put_module_level(Instance, :info)
    on_exit(fn -> Logger.delete_module_level(Instance) end)
    first = System.unique_integer([:positive]) + 4_137_000
    %{first: first, second: first + 1}
  end

  defp lines(character_id, text) do
    character_id
    |> LogBuffer.lines(limit: 4_000)
    |> Enum.map(& &1.text)
    |> Enum.filter(&String.contains?(&1, text))
  end

  defp zone_metadata({world_id, instance_id}) do
    [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {world_id, instance_id})
    {:dictionary, dictionary} = Process.info(pid, :dictionary)
    Map.new(dictionary[:"$logger_metadata$"] || %{})
  end

  test "two players press in one zone: each line carries its own player", %{first: first, second: second} do
    zone = start_zone(scripts: [{:map, :all, Tank, nil}])
    a = enter(zone, connection(), id: first)
    b = enter(zone, connection(), id: second)
    [%{entity: %{guid: tank}}] = creatures_of(zone, @tank, {2.0, 0.0, 0.0}, 1.0)

    # The second player is the last who changed an action bar (a slot that isn't there: refused, and logged).
    :ok = Instance.spec_request(zone, b, {:shortcut, %ClientNonSpellActionSetChanges{action_bar_index: 63, spec_index: 7}})
    assert eventually(fn -> lines(second, "shortcut refused") != [] end, 2_000)

    Instance.activate_unit(zone, a, tank, :plain)
    Instance.activate_unit(zone, b, @not_here, :plain)

    assert eventually(fn -> lines(second, "pressed unit #{@not_here}") != [] end, 2_000)
    assert [_] = lines(first, "pressed unit #{tank} (plain, creature #{@tank})")
    assert [] = lines(first, "pressed unit #{@not_here}")
    assert [] = lines(second, "pressed unit #{tank} ")
  end

  test "a player's request leaves nobody's id on the zone's later lines", %{second: second} do
    zone = start_zone()
    guid = enter(zone, connection(), id: second)
    :ok = Instance.spec_request(zone, guid, {:shortcut, %ClientNonSpellActionSetChanges{action_bar_index: 63, spec_index: 7}})
    assert eventually(fn -> lines(second, "shortcut refused") != [] end, 2_000)

    metadata = zone_metadata(zone)
    refute Map.has_key?(metadata, :character_id)
    assert %{zone_id: _, instance_id: _} = metadata
  end

  test "during/2 names the player for its own lines only, and puts back what was there" do
    Logger.metadata(character_id: 1, zone_id: 22)

    assert :done =
             LogPlayer.during([character_id: 2, character: "Two"], fn ->
               assert %{character_id: 2, character: "Two", zone_id: 22} = Map.new(Logger.metadata())
               :done
             end)

    assert %{character_id: 1, zone_id: 22} = metadata = Map.new(Logger.metadata())
    refute Map.has_key?(metadata, :character)

    assert_raise RuntimeError, fn -> LogPlayer.during([character_id: 3], fn -> raise "stops" end) end
    assert Logger.metadata()[:character_id] == 1
  end
end
