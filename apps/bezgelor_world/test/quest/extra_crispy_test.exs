defmodule BezgelorWorld.Quest.ExtraCrispyTest do
  @moduledoc """
  "Extra Crispy" (5531) and its Dominion twin (5718): twelve corpses in Outbreak Fen are burnt with a dead soldier's
  flamethrower, which the quest before it (5530, 5717) finds. GitHub #2992, report 3500: the flamethrower was not seen in
  the character's hands.

  A corpse's activate spell (45693, "Burn Corpse") is a cast of 3 s whose DisguiseOutfit row holds ItemDisplay 2332 as
  the main weapon for those 3 s; the jet of fire comes out of that weapon's slot. As the cast ends the corpse counts and
  leaves, for everybody.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 300_000

  @whitevale 51
  @flamethrower 2332
  @weapon_slot 20
  @burn_corpse 45_693
  @cast_ms 3_000

  # {the faction's name, its id, the quest before, its dead owner of the flamethrower, his place, his text, this quest}
  @sides [
    {"Exile", 167, 5530, 24_572, {3687.6, -975.0, 18.0}, 206_530, 5531},
    {"Dominion", 166, 5717, 25_031, {3907.0, -966.706, 43.818}, 209_924, 5718}
  ]

  # A Fallen Trooper Corpse (creature_spawns.json), and one of the other kind.
  @trooper {24_308, {3667.938, -975.4702, -7.967537}}
  @soldier 24_310

  setup do
    id = 75_200 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {side, faction, before, owner, at, text, quest} <- @sides do
    test "#{side}: the dead owner's flamethrower is told of once, and his step is done", %{id: id} do
      {owner, at} = {unquote(owner), unquote(Macro.escape(at))}
      save_quest(id, unquote(before))

      bindings =
        for {module, args} <- Registry.lookup(:creature, owner),
            do: {:creature, [owner], module, args}

      zone =
        start_zone(
          world_id: @whitevale,
          instance_id: id,
          load_timeout: 240_000,
          scripts: bindings
        )

      player =
        enter(zone, connection(),
          id: id,
          position: beside(at),
          character: [level: 25, faction_id: unquote(faction)]
        )

      [%{entity: %{guid: unit, position: place}} | _] = creatures_of(zone, owner, at, 3.0)

      use_unit(zone, player, unit, place, 1)

      # The panel in the middle, below the character (Center), 5 s.
      assert await_packet(:server_story_panel_custom_show, 5_000) ==
               <<unquote(text)::little-32, 0::little-32, 0, 0::little-32, 3::little-32,
                 5_000::little-32, 0::little-32>>

      assert eventually(fn -> progress(id, unquote(before)) == 1 end, 4_000)

      # He stays where he lies; a second use neither shows the panel again nor counts.
      use_unit(zone, player, unit, place, 2)
      refute_packet(:server_story_panel_custom_show, 1_500)
      assert script_errors(zone) == []
    end

    test "#{side}: the flamethrower is held while a corpse burns, and the corpse goes for everybody",
         %{id: id} do
      {corpse, at} = @trooper
      save_quest(id, unquote(quest))
      zone = start_zone(world_id: @whitevale, instance_id: id, load_timeout: 240_000, scripts: [])

      player =
        enter(zone, connection(),
          id: id,
          position: beside(at),
          character: [level: 25, faction_id: unquote(faction)]
        )

      [%{entity: %{guid: unit, position: place}} | _] = creatures_of(zone, corpse, at, 1.0)
      watcher = start_watcher(zone, id + 1, at, unquote(faction), unit)
      collect_packets(300)

      use_unit(zone, player, unit, place, 1)
      seen = burnt(player)

      # The flamethrower comes with the first phase, not with a later one, and goes again.
      assert Enum.find_index(seen, &(&1 == {:weapon, @flamethrower})) < nth(seen, :go, 2)
      assert {:weapon, own} = Enum.find(Enum.reverse(seen), &match?({:weapon, _}, &1))
      refute own == @flamethrower

      # One use burns one corpse, 1 of 12, and counts with the last phase, the end of the 3 s.
      assert Enum.count(seen, &(&1 == :count)) == 1
      assert nth(seen, :count, 1) > nth(seen, :go, 3)
      assert progress(id, unquote(quest)) == 1
      assert eventually(fn -> creatures_of(zone, corpse, at, 1.0) == [] end, 2_000)

      # The other player saw the flamethrower, and the corpse is gone for them too.
      assert_receive {:watcher, {:weapon, @flamethrower}}, 2_000
      assert_receive {:watcher, {:forget, ^unit}}, 2_000
      send(watcher, :stop)
    end
  end

  # The spell leaves its look on the corpse without an end; the corpse's next life begins without it (#2762).
  test "a corpse that was burnt is back as it was, and burns again", %{id: id} do
    {corpse, at} = @trooper
    save_quest(id, 5718)
    zone = start_zone(world_id: @whitevale, instance_id: id, load_timeout: 240_000, scripts: [])

    player =
      enter(zone, connection(),
        id: id,
        position: beside(at),
        character: [level: 25, faction_id: 166]
      )

    [%{entity: %{guid: unit, position: place}} | _] = creatures_of(zone, corpse, at, 1.0)
    collect_packets(300)

    use_unit(zone, player, unit, place, 1)
    burnt(player)
    assert eventually(fn -> creatures_of(zone, corpse, at, 1.0) == [] end, 2_000)

    send(GenServer.whereis(Instance.via_tuple(@whitevale, id)), {:respawn_creature, unit})
    assert eventually(fn -> creatures_of(zone, corpse, at, 1.0) != [] end, 1_000)
    assert Map.get(Instance.get_creature(zone, unit), :auras, %{}) == %{}

    use_unit(zone, player, unit, place, 2)
    burnt(player)
    assert progress(id, 5718) == 2
    assert eventually(fn -> creatures_of(zone, corpse, at, 1.0) == [] end, 2_000)
  end

  test "both kinds of corpse burn by the same spell, which holds the flamethrower for its whole cast" do
    for corpse <- [elem(@trooper, 0), @soldier] do
      {:ok, %{spell4IdActivate00: spell}} = BezgelorData.Store.get_creature_full(corpse)
      assert spell == @burn_corpse
    end

    assert [%{dataBits01: @flamethrower, durationTime: @cast_ms}] =
             Enum.filter(
               BezgelorData.Store.get_spell4_effects(@burn_corpse),
               &(&1.effectType == 112)
             )
  end

  defp save_quest(id, quest) do
    MemoryStore.reset(id)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0], reset: nil})
  end

  defp progress(id, quest),
    do: id |> MemoryStore.dump() |> get_in([:quests, quest, :objectives]) |> hd()

  defp use_unit(zone, player, unit, at, n) do
    near = beside(at)
    Instance.player_moved(zone, player, near, {Telegraph.angle_to(near, at), 0.0, 0.0})
    Instance.activate_unit(zone, player, unit, :cast, n)
  end

  defp beside({x, y, z}), do: {x + 1.5, y, z}

  # What the player is sent while a corpse burns, in order: `:go` for each phase of the cast, `{:weapon, display}` for each
  # look of their own (the main weapon in it, nil: none), `:count` for the step's count. Until the step has counted and
  # the flamethrower is gone again.
  defp burnt(player, cast \\ nil, seen \\ []) do
    held? = {:weapon, @flamethrower} in seen

    if :count in seen and held? and match?({:weapon, own} when own != @flamethrower, last_look(seen)) do
      Enum.reverse(seen)
    else
      receive do
        # (the client's own press, the one of this test, is confirmed; the others see it start)
        {:sent, :server_spell_confirm_cast, data, _verdict} ->
          burnt(player, SpellPacketDecode.confirm(data).server_unique_id, seen)

        {:sent, :server_spell_go, data, _verdict} ->
          go? = SpellPacketDecode.go(data).server_unique_id == cast
          burnt(player, cast, if(go?, do: [:go | seen], else: seen))

        {:sent, :server_entity_visual_update, data, _verdict} ->
          burnt(player, cast, if(unit(data) == player, do: [{:weapon, weapon(data)} | seen], else: seen))

        {:sent, :server_quest_objective_update, _data, _verdict} ->
          burnt(player, cast, [:count | seen])
      after
        10_000 -> flunk("the corpse did not burn to the end: #{inspect(Enum.reverse(seen))}")
      end
    end
  end

  defp last_look(seen), do: Enum.find(seen, &match?({:weapon, _}, &1))

  # Where the `n`th `what` is in `seen`.
  defp nth(seen, what, n) do
    places = for {^what, i} <- Enum.with_index(seen), do: i
    Enum.at(places, n - 1) || flunk("no #{n} of #{inspect(what)}: #{inspect(seen)}")
  end

  defp unit(data), do: look(data).unit_id

  defp weapon(data) do
    case List.keyfind(look(data).item_visuals, @weapon_slot, 0) do
      {_slot, display, _colour, _dye} -> display
      nil -> nil
    end
  end

  defp look(data) do
    {:ok, update, _rest} = ServerEntityVisualUpdate.read(PacketReader.new(data))
    update
  end

  # Another player beside the corpse `unit`, who sees it, and whose packets come to the test as `{:watcher, what}`.
  defp start_watcher(zone, id, {x, y, z}, faction, unit) do
    test = self()
    watcher = spawn_link(fn -> watch(test) end)
    connection = connection(watcher)
    BezgelorWorld.CreatureViewers.add(unit, connection)

    enter(zone, connection,
      id: id,
      position: {x, y, z + 3.0},
      character: [level: 25, faction_id: faction]
    )

    watcher
  end

  defp watch(test) do
    receive do
      :stop ->
        :ok

      {:sent, :server_entity_visual_update, data, _verdict} ->
        send(test, {:watcher, {:weapon, weapon(data)}})
        watch(test)

      {:forget_creature, unit} ->
        send(test, {:watcher, {:forget, unit}})
        watch(test)

      _other ->
        watch(test)
    end
  end
end
