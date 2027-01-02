defmodule BezgelorWorld.Quest.SergeantKormakCopiesTest do
  @moduledoc """
  "They're Back!" (3766, Algoroc; issue 1626) needs "He's the Brains" (3765) completed, and from then on only the later
  Sergeant Kormak (21263) gives it. He stood nowhere, so nobody could take the quest. He stands on the spot of the earlier
  one (16664), so a player must never see both.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.StepCopies

  alias BezgelorWorld.Quest.{Info, MemoryStore, Relations}

  @algoroc 51
  @kormak 16_664
  @kormak_after 21_263
  @kormaks [@kormak, @kormak_after]
  @hes_the_brains 3765
  @theyre_back 3766
  # The quests he alone, as 16664, takes in.
  @own [3785, 3786, 4952, 4539]
  # Of those, the ones nobody else gives: Unwelcome Guests and DRED Reckoning.
  @given [3785, 4952]

  test "each stands once, on one spot" do
    assert [{x, _, z}] = @algoroc |> places(@kormak) |> Enum.map(&List.to_tuple(Enum.take(&1, 3)))
    assert [[a, _, b | _]] = places(@algoroc, @kormak_after)
    assert abs(a - x) < 0.1 and abs(b - z) < 0.1
  end

  test "a player sees exactly one Sergeant Kormak at every state of his quests, and none of them is lost" do
    assert Enum.sort(Relations.givers(@theyre_back)) == @kormaks
    for quest <- @own, do: assert(Relations.receivers(quest) == [@kormak])
    for quest <- @given, do: assert(Relations.givers(quest) == [@kormak])

    for log <- logs([@hes_the_brains, @theyre_back | @own]) do
      seen = seen(@kormaks, log)
      assert length(seen) == 1, "#{inspect(seen)} with #{inspect(log)}"

      assert lost([@theyre_back | @given], log, seen) == [],
             "nobody gives it with #{inspect(log)}"
    end

    assert seen(@kormaks, []) == [@kormak]
    # Unwelcome Guests and DRED Reckoning are still to take, from the earlier one.
    assert seen(@kormaks, [{@hes_the_brains, 3}]) == [@kormak]
    taken = for quest <- @given, do: {quest, 1}
    assert seen(@kormaks, [{@hes_the_brains, 1} | taken]) == [@kormak]
    assert seen(@kormaks, [{@hes_the_brains, 2} | taken]) == [@kormak_after]
    assert seen(@kormaks, [{@hes_the_brains, 3} | taken]) == [@kormak_after]
    # His own quests are handed in "via your Datachron" (Quest2 flag 0x8), so nobody has to stay for that.
    for quest <- @own do
      {:ok, info} = Info.get(quest)
      assert Info.communicator_received?(info)
    end

    assert seen(@kormaks, [{@hes_the_brains, 3}, {3785, 2}, {4952, 2}]) == [@kormak_after]
  end

  test "with He's the Brains handed in Sergeant Kormak is there and gives They're Back!" do
    id = 1_626_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # "Deadstar Annihilation" (3780) comes before it too.
    for quest <- [3780, @hes_the_brains | @given], do: MemoryStore.save_quest(id, row({quest, 3}))

    zone = start_zone(world_id: @algoroc, instance_id: id, load_timeout: 120_000)
    [[x, y, z | _]] = places(@algoroc, @kormak_after)
    spot = {x, y, z}

    guid =
      enter(zone, connection(), id: id, position: spot, character: [level: 8, faction_id: 167])

    hidden = Instance.hidden_units(zone, guid)

    assert [%{entity: %{creature_id: @kormak_after, guid: kormak}}] =
             for(
               creature <- @kormaks,
               c <- creatures_of(zone, creature, spot, 10.0),
               c.entity.guid not in hidden,
               do: c
             )

    Instance.entity_interact(zone, guid, kormak)
    Instance.quest_accept(zone, guid, @theyre_back)

    # ("Look to the sky" is done as it is taken: accepted or achieved.)
    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, @theyre_back, :state]) in [1, 2] end,
             5_000
           )
  end
end
