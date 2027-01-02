defmodule BezgelorWorld.Scripts.EldanPrimalLockTest do
  @moduledoc """
  Issue 4111: in High Henge, Galeras, the four Eldan Buttons did nothing after
  the Scientist mission "ANALYSIS: Eldan Primal Lock" (709), no light came, and no order opened the door of
  the exo-lab. `BezgelorWorld.Scripts.EldanPrimalLock` is the lock, the door, and the way back out.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Path.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.EldanPrimalLock
  alias BezgelorWorld.Spell.Prerequisite

  @moduletag :path_missions

  @galeras 51
  @scientist 2
  @mission 709
  @middle {4465.0, -680.07, -2850.4}
  @door 19_618
  @door_at {4443.77, -681.391, -2850.34}
  @panel 19_670
  @panel_at {4421.63, -680.402, -2858.56}
  @field 19_671
  @field_at {4430.01, -678.237, -2868.56}
  @before_the_field {4430.0, -678.05, -2866.5}

  setup do
    id = 9_411_100 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @galeras,
        instance_id: 411_100 + System.unique_integer([:positive]),
        scripts: [{:map, :all, EldanPrimalLock, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp scientist(zone, id, position, opts \\ []) do
    episode = Paths.episode(Paths.mission(@mission).pathEpisodeId)

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        health: 100_000,
        character: [
          active_path: @scientist,
          world_zone_id: episode.worldZoneId,
          faction_id: 167,
          level: 50
        ]
      )

    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)

    if Keyword.get(opts, :done, true),
      do: Instance.path_admin(zone, id, {:complete_mission, @mission})

    collect_packets(200)
    guid
  end

  defp unit(zone, creature, at, range \\ 3.0) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, creature, at, range), "no #{creature}"
    guid
  end

  # The four buttons stand 3.7 to 4.1 m around the middle.
  defp button(zone, creature), do: unit(zone, creature, @middle, 5.0)

  defp state(zone), do: script_state(zone, "EldanPrimalLock")
  defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

  defp lights(zone) do
    for button <- EldanPrimalLock.buttons(),
        {creature, at} = EldanPrimalLock.light(button),
        creatures_of(zone, creature, at, 0.5) != [],
        do: button
  end

  defp coordinates(position) when is_tuple(position), do: Tuple.to_list(position)
  defp coordinates(position), do: position

  # The button's own activate spell (48456, 2 s), as the client uses it.
  defp press(zone, guid, button) do
    before = state(zone).press
    Instance.activate_unit(zone, guid, button(zone, button), :cast)
    assert eventually(fn -> state(zone).press > before end, 8_000), "#{button} was not pressed"
  end

  test "the rule: each of the 24 orders opens on its own four buttons, and only then" do
    buttons = EldanPrimalLock.buttons()

    orders =
      for a <- buttons,
          b <- buttons -- [a],
          c <- buttons -- [a, b],
          d <- buttons -- [a, b, c],
          do: [a, b, c, d]

    assert length(orders) == 24

    for order <- orders do
      assert for(
               {button, lit} <- Enum.with_index(order),
               do: EldanPrimalLock.press(order, lit, button)
             ) ==
               [:right, :right, :right, :open]

      for lit <- 0..3, button <- buttons, button != Enum.at(order, lit) do
        expected = if button in Enum.take(order, lit), do: :lit, else: :wrong
        assert EldanPrimalLock.press(order, lit, button) == expected
      end
    end
  end

  test "the lights are the client's four puzzle pieces, at its four places over the buttons" do
    for {button, location} <- Enum.zip(EldanPrimalLock.buttons(), 14_624..14_627) do
      {creature, {x, y, z}} = EldanPrimalLock.light(button)
      {:ok, row} = Store.get_creature_full(creature)
      assert row.description =~ "Scientist m709 Puzzle Piece #{location - 14_623}"
      {:ok, place} = Store.get_world_location(location)
      assert_in_delta place.position0, x, 0.01
      assert_in_delta place.position1, y, 0.01
      assert_in_delta place.position2, z, 0.01
    end

    assert Prerequisite.met?(6_210, %{
             path_missions: %{@mission => %{progress: %{completed: true}}}
           })

    refute Prerequisite.met?(6_210, %{path_missions: %{}})

    assert Enum.any?(Registry.lookup(:map, @galeras), &match?({EldanPrimalLock, _}, &1)),
           "Galeras does not load the lock"
  end

  test "right buttons light up, a wrong one puts them out, the fourth opens the door until it shuts",
       %{
         id: id,
         zone: zone
       } do
    guid = scientist(zone, id, @middle)
    door = unit(zone, @door, @door_at)
    refute open?(zone, door)
    [first, second, third, fourth] = state(zone).order

    press(zone, guid, first)

    assert eventually(fn -> lights(zone) == [first] end, 3_000),
           "no light: #{inspect(lights(zone))}"

    press(zone, guid, third)
    assert eventually(fn -> lights(zone) == [] end, 3_000), "a wrong button left a light"
    assert state(zone).order == [first, second, third, fourth]

    for button <- [first, second, third], do: press(zone, guid, button)
    refute open?(zone, door)
    assert eventually(fn -> lights(zone) == Enum.sort([first, second, third]) end, 3_000)
    hold_timers(zone, script(zone, "EldanPrimalLock").id)
    press(zone, guid, fourth)

    assert eventually(fn -> open?(zone, door) end, 3_000),
           "the fourth button did not open the door"

    assert eventually(fn -> length(lights(zone)) == 4 end, 3_000)

    # An earlier press's timer changes nothing; the last one's shuts the door and clears the lights.
    trigger(zone, "EldanPrimalLock", :on_timer, [:shut, state(zone).press - 1])
    assert open?(zone, door)
    trigger(zone, "EldanPrimalLock", :on_timer, [:shut, state(zone).press])
    assert eventually(fn -> not open?(zone, door) and lights(zone) == [] end, 3_000)
    assert %{lit: 0, open: false} = state(zone)
  end

  test "lights nobody adds to go out, and the order stays", %{id: id, zone: zone} do
    guid = scientist(zone, id, @middle)
    order = state(zone).order
    press(zone, guid, hd(order))
    assert eventually(fn -> lights(zone) == [hd(order)] end, 3_000)
    trigger(zone, "EldanPrimalLock", :on_timer, [:idle, state(zone).press])
    assert eventually(fn -> lights(zone) == [] end, 3_000)
    assert %{lit: 0, order: ^order} = state(zone)
  end

  test "the lock is one for all: another Scientist's wrong button puts out the first one's light",
       %{
         id: id,
         zone: zone
       } do
    guid = scientist(zone, id, @middle)
    other_id = id + 1_000_000
    MemoryStore.reset(other_id)
    on_exit(fn -> MemoryStore.reset(other_id) end)
    other = scientist(zone, other_id, @middle)
    [first, second, _third, fourth] = state(zone).order

    press(zone, guid, first)
    press(zone, other, second)
    assert eventually(fn -> lights(zone) == Enum.sort([first, second]) end, 3_000)
    press(zone, other, fourth)
    assert eventually(fn -> lights(zone) == [] end, 3_000)
    assert %{lit: 0} = state(zone)
  end

  test "without the mission done the buttons do nothing", %{id: id, zone: zone} do
    guid = scientist(zone, id, @middle, done: false)
    first = hd(state(zone).order)
    button = button(zone, first)
    Instance.activate_unit(zone, guid, button, :cast)
    Process.sleep(3_500)
    assert %{lit: 0, press: 0} = state(zone)
    assert lights(zone) == []
  end

  test "inside, the Teleport Panel lowers the field, and the pad in it leads back to the buttons",
       %{
         id: id,
         zone: zone
       } do
    {x, y, z} = @panel_at
    guid = scientist(zone, id, {x + 1.5, y, z}, done: false)
    field = unit(zone, @field, @field_at)
    refute open?(zone, field)

    Instance.activate_unit(zone, guid, unit(zone, @panel, @panel_at), :cast)
    assert eventually(fn -> open?(zone, field) end, 8_000), "the field is still up"
    refute_receive {:teleport_to, _}, 1_200

    Instance.player_moved(zone, guid, @before_the_field, nil)
    assert_receive {:teleport_to, location}, 3_000
    {:ok, back} = Store.get_world_location(14_584)
    [x, y, z] = coordinates(location.position)
    assert_in_delta back.position0, x, 0.1
    assert_in_delta back.position1, y, 0.1
    assert_in_delta back.position2, z, 0.1
    refute_receive {:teleport_to, _}, 1_200

    trigger(zone, "EldanPrimalLock", :on_timer, [:field_up, state(zone).field])
    assert eventually(fn -> not open?(zone, field) end, 3_000)
  end
end
