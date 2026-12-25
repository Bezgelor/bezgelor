defmodule BezgelorWorld.Housing.HousingModelTest do
  @moduledoc """
  The Housing Model hologram (Creature2 26350) at the Housing of the Future exhibits, in Illium and in Thayd:
  "Use the Housing Model hologram to visit your Sky Plot." Reports (#1009): it only played its animation. Its
  use does the last step of "Housing of the Future" (9159, 9160), says a line and asks "Teleport to your home in the
  sky?"; a yes takes the player to their residence, and with a no they stay to hand the quest in (#3317, recordings
  of the live quest: https://www.youtube.com/watch?v=VZJO0GrTV50&t=836 and
  https://www.youtube.com/watch?v=73ba5XMFOCg&t=55).
  The units are the captured ones of the two capitals, used as the client does, by their activate spell (Spell4 116).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase

  alias BezgelorCore.{EntityId, Telegraph}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Housing
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @moduletag timeout: 120_000

  @hologram 26_350
  # The spell that asks (ClientSideInteraction 469), and what the hologram says.
  @question 39_110
  @npc_say 20
  @line "Protostar technology transports you to your house... for money!"
  # The client's answers: the window is open (3), then yes (1) or no (0).
  @started 3
  @yes 1
  @no 0
  @house 1229

  # city => {its world, its faction and a race of it, the hologram's place, the quest whose last step it is}
  @cities %{
    "Illium" => {22, {166, 5}, {-3269.371, -902.1753, -823.671}, 9159},
    "Thayd" => {51, {167, 1}, {4049.67, -819.9777, -1698.48}, 9160}
  }

  for city <- ["Illium", "Thayd"] do
    test "#{city}: the hologram asks, and a yes takes a player to their own residence" do
      {zone, character, quest} = city(unquote(city), 14)
      {:ok, residence} = Housing.ensure_residence(character)

      {guid, unit} = use_hologram(zone, character, unquote(city))
      {cast, said} = await_question()
      assert npc_say("Housing Model", @line, unit) in said

      # The step counts with the window open, and nobody goes anywhere before the answer.
      assert eventually(fn -> objectives(character.id, quest) == [1, 1, 4, 1] end, 4_000)
      refute_received {:teleport_to, _}

      answer(zone, guid, cast, @yes)

      assert_receive {:teleport_to, %{world_id: @house, instance: %{owner: owner}} = location},
                     5_000

      assert owner == {:residence, residence.id}
      assert location.position == Housing.entrance(residence).position
    end
  end

  test "a player who says no stays, with the step done" do
    {zone, character, quest} = city("Thayd", 14)
    {:ok, _residence} = Housing.ensure_residence(character)

    {guid, _unit} = use_hologram(zone, character, "Thayd")
    {cast, _said} = await_question()
    answer(zone, guid, cast, @no)

    assert eventually(fn -> objectives(character.id, quest) == [1, 1, 4, 1] end, 4_000)
    refute_receive {:teleport_to, _}, 1_000
  end

  test "used again with the window open, it asks no second time" do
    {zone, character, _quest} = city("Thayd", 14)
    {:ok, _residence} = Housing.ensure_residence(character)

    {guid, unit} = use_hologram(zone, character, "Thayd")
    {cast, _said} = await_question()
    Instance.activate_unit(zone, guid, unit, :cast, 8)
    assert questions(for {:server_spell_start, data} <- collect_packets_for(2_500), do: data) == []

    answer(zone, guid, cast, @yes)
    assert_receive {:teleport_to, %{world_id: @house}}, 5_000
  end

  test "the hologram stays after it did the quest's step, and asks again" do
    {zone, character, quest} = city("Thayd", 14)
    {:ok, _residence} = Housing.ensure_residence(character)

    {guid, unit} = use_hologram(zone, character, "Thayd")
    {cast, _said} = await_question()
    answer(zone, guid, cast, @no)
    assert eventually(fn -> objectives(character.id, quest) == [1, 1, 4, 1] end, 4_000)

    # Not taken from view, as a spent quest unit is.
    refute_receive {:connection_message, {:hide_creature, ^unit}}, 1_000
    Instance.activate_unit(zone, guid, unit, :cast, 8)
    {cast, _said} = await_question()
    answer(zone, guid, cast, @yes)
    assert_receive {:teleport_to, %{world_id: @house}}, 5_000
  end

  test "a player without a residence stays, and is told" do
    {zone, character, _quest} = city("Illium", 3)
    assert Housing.residence_of(character.id) == nil

    {guid, _unit} = use_hologram(zone, character, "Illium")
    {cast, _said} = await_question()
    answer(zone, guid, cast, @yes)

    assert_receive {:sent, :server_chat, _, _}, 5_000
    refute_received {:teleport_to, _}
  end

  test "combat starting while the question is open prevents the trip but keeps the step" do
    {zone, character, quest} = city("Illium", 14)
    {:ok, _residence} = Housing.ensure_residence(character)
    {guid, _unit} = use_hologram(zone, character, "Illium")
    {cast, _said} = await_question()

    {_, _, {x, y, z}, _} = @cities["Illium"]
    foe = place(zone, {x + 3.0, y, z})
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    Instance.creature_enter_combat(zone, foe, guid)
    assert eventually(fn -> MapSet.member?(zone_state(zone).players_in_combat, guid) end, 4_000)
    assert Map.has_key?(zone_state(zone).player_info[guid].caster.pending, cast)

    answer(zone, guid, cast, @yes)
    refute Map.has_key?(zone_state(zone).player_info[guid].caster.pending, cast)
    refute_received {:teleport_to, _}
    line = ServerChat.system(BezgelorWorld.Zone.HousingExit.combat_message())
    {:ok, writer} = ServerChat.write(line, PacketWriter.new())
    expected = PacketWriter.to_binary(writer)
    assert_receive {:sent, :server_chat, ^expected, _}, 5_000
    assert eventually(fn -> objectives(character.id, quest) == [1, 1, 4, 1] end, 4_000)
  end

  test "a player in combat stays, and is told, not asked" do
    {zone, character, quest} = city("Illium", 14)
    {:ok, _residence} = Housing.ensure_residence(character)
    {guid, unit} = beside_hologram(zone, character, "Illium")

    # In combat as the zone counts it: on a creature's threat list.
    {_, _, {x, y, z}, _} = @cities["Illium"]
    Instance.creature_enter_combat(zone, place(zone, {x + 3.0, y, z}), guid)

    assert eventually(
             fn -> MapSet.member?(zone_state(zone).players_in_combat, guid) end,
             4_000
           )

    Instance.activate_unit(zone, guid, unit, :cast, 7)
    assert_receive {:sent, :server_chat, _, _}, 5_000
    # (the use was taken: the quest's step counts)
    assert eventually(fn -> objectives(character.id, quest) == [1, 1, 4, 1] end, 4_000)
    assert questions(for {:server_spell_start, data} <- collect_packets_for(500), do: data) == []
    refute_received {:teleport_to, _}
  end

  # The hologram's window opens: the cast that waits for the answer, and the chat lines sent by then.
  defp await_question(said \\ []) do
    receive do
      {:sent, :server_chat, data, _} ->
        await_question([data | said])

      {:sent, :server_spell_start, data, _} ->
        case questions([data]) do
          [cast] -> {cast, said}
          [] -> await_question(said)
        end
    after
      5_000 -> flunk("the hologram asked nothing")
    end
  end

  # The chat line of a creature: "[NPC Say] <name>: <text>", with its bubble over the unit.
  defp npc_say(name, text, unit) do
    line = %ServerChat{channel_type: @npc_say, from_name: name, text: text, unit_id: unit}
    {:ok, writer} = ServerChat.write(line, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # The casts of the question among ServerSpellStart payloads (the cast's id, 32 bits, then the Spell4 id, 18).
  defp questions(starts) do
    for data <- starts,
        {:ok, cast, r} <- [PacketReader.read_uint32(PacketReader.new(data))],
        {:ok, @question, _} <- [PacketReader.read_bits(r, 18)],
        do: cast
  end

  defp answer(zone, guid, cast, answer) do
    Instance.client_side_interaction(zone, guid, cast, @started)
    Instance.client_side_interaction(zone, guid, cast, answer)
  end

  # A creature that stands at `position`; its unit.
  defp place(zone, {x, y, z}) do
    test = self()

    :sys.replace_state(pid(zone), fn state ->
      spawn_def = %{
        entity_type: 0,
        creature_id: 2,
        position: [x, y, z],
        rotation: {0.0, 0.0, 0.0},
        area_id: 0,
        display_info: 0,
        outfit_info: 0,
        faction1: 219,
        faction2: 219,
        respawn_time_ms: 0
      }

      {{:ok, guid}, creatures} = Creatures.spawn_dynamic(state.zone_creatures, spawn_def)
      send(test, {:placed, guid})
      %{state | zone_creatures: creatures}
    end)

    assert_receive {:placed, guid}
    guid
  end

  defp zone_state(zone), do: :sys.get_state(pid(zone))
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  # A city's zone, and a character of its faction with the city's quest at its last step. (The zone first: the database
  # connection it shares with the test is made with it, and only what is written on that one is there for it.)
  defp city(name, level) do
    {world, {faction, race}, _at, quest} = @cities[name]

    # What the registry binds to the hologram, as the city's own zone has it.
    scripts =
      for {module, args} <- Registry.lookup(:creature, @hologram),
          do: {:creature, [@hologram], module, args}

    zone =
      start_zone(
        world_id: world,
        instance_id: 860_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {_account, character} =
      account_with_character(%{faction_id: faction, race: race, level: level})

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    log = %{id: quest, state: 1, flags: 2, objectives: [1, 1, 4, 0], reset: nil}
    MemoryStore.save_quest(character.id, log)
    {zone, character, quest}
  end

  # The player stands by the hologram and uses it, as the client does: `{the player's unit, the hologram's}`.
  defp use_hologram(zone, character, name) do
    {guid, unit} = beside_hologram(zone, character, name)
    Instance.activate_unit(zone, guid, unit, :cast, 7)
    {guid, unit}
  end

  defp beside_hologram(zone, character, name) do
    {_, _, {x, y, z} = at, _} = @cities[name]
    near = {x + 1.5, y, z}

    guid =
      enter(zone, connection(),
        id: character.id,
        position: near,
        character: [level: character.level, faction_id: character.faction_id],
        health: 1_000
      )

    assert guid == EntityId.player(character.id)
    [%{entity: %{guid: unit}}] = creatures_of(zone, @hologram, at, 1.0)
    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, at), 0.0, 0.0})
    _ = collect_packets(300)
    {guid, unit}
  end

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]
end
