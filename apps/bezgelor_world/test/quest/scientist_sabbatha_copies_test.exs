defmodule BezgelorWorld.Quest.ScientistSabbathaCopiesTest do
  @moduledoc """
  "High Cliff Research" (4928, Galeras; issue 1626) is given by Scientist Sabbatha 18592 until "Delicious Datachron" (4929) is
  achieved, and by 19048 from then on. 19048 stood nowhere, so a player who did 4929 first could not take 4928.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.StepCopies

  alias BezgelorWorld.Quest.{MemoryStore, Relations}

  @algoroc 51
  @sabbatha 18_592
  @sabbatha_after 19_048
  @sabbathas [@sabbatha, @sabbatha_after]
  @high_cliff_research 4928
  @delicious_datachron 4929

  test "each stands once, on one spot" do
    assert [[x, _, z | _]] = places(@algoroc, @sabbatha)
    assert [[a, _, b | _]] = places(@algoroc, @sabbatha_after)
    assert abs(a - x) < 0.1 and abs(b - z) < 0.1
  end

  test "a player sees exactly one Scientist Sabbatha at every state of the two quests, and she gives hers" do
    assert Enum.sort(Relations.givers(@high_cliff_research)) == @sabbathas

    for log <- logs([@high_cliff_research, @delicious_datachron]) do
      seen = seen(@sabbathas, log)
      assert length(seen) == 1, "#{inspect(seen)} with #{inspect(log)}"
      assert lost([@high_cliff_research], log, seen) == [], "nobody gives it with #{inspect(log)}"
    end

    assert seen(@sabbathas, []) == [@sabbatha]
    assert seen(@sabbathas, [{@delicious_datachron, 3}]) == [@sabbatha_after]
  end

  test "with Delicious Datachron handed in first she gives High Cliff Research" do
    id = 1_626_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, row({@delicious_datachron, 3}))

    zone = start_zone(world_id: @algoroc, instance_id: id, load_timeout: 120_000)
    [[x, y, z | _]] = places(@algoroc, @sabbatha_after)
    spot = {x, y, z}

    guid =
      enter(zone, connection(), id: id, position: spot, character: [level: 18, faction_id: 167])

    hidden = Instance.hidden_units(zone, guid)

    assert [%{entity: %{creature_id: @sabbatha_after, guid: sabbatha}}] =
             for(
               creature <- @sabbathas,
               c <- creatures_of(zone, creature, spot, 10.0),
               c.entity.guid not in hidden,
               do: c
             )

    Instance.entity_interact(zone, guid, sabbatha)
    Instance.quest_accept(zone, guid, @high_cliff_research)

    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, @high_cliff_research, :state]) == 1 end,
             5_000
           )
  end
end
