defmodule BezgelorWorld.Scripts.AutomatedRepairsTest do
  @moduledoc """
  "Automated Repairs" (5860, Levian Bay, Security Hub Sigma), GitHub #5074: using an Eldan Control Panel lowered no force
  field and no Repair Construct came out. The fields (Creature2 26171) stand on the tubes' props now, each with the
  checklist bit of its panel, by which the client takes it down; `BezgelorWorld.Scripts.AutomatedRepairs` sends the construct.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.AutomatedRepairs
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Creatures

  @quest 5860
  @field 26_171
  @construct 26_166
  # The panels, in the order of the quest's steps.
  @panels [26_173, 51_051, 51_052, 51_053]
  @by_the_first {-1577.0, -1061.8, -5917.0}

  defp flat([x, _, z], [tx, _, tz]), do: :math.sqrt((x - tx) ** 2 + (z - tz) ** 2)

  defp defs_of(creature) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(1387)
    Enum.filter(defs, &(&1.creature_id == creature))
  end

  test "each tube has a field on both its props, with the bit of the panel beside it" do
    fields = defs_of(@field)
    assert length(fields) == 8
    assert fields |> Enum.map(& &1.active_prop_id) |> Enum.uniq() |> length() == 8

    for creature <- @panels do
      assert [panel] = defs_of(creature)
      {beside, others} = Enum.split_with(fields, &(flat(&1.position, panel.position) < 15.0))
      assert length(beside) == 2
      assert Enum.all?(beside, &(&1.quest_checklist_idx == panel.quest_checklist_idx))
      refute Enum.any?(others, &(&1.quest_checklist_idx == panel.quest_checklist_idx))
    end
  end

  test "each construct's way starts in the tube of its panel" do
    fields = defs_of(@field)

    for {creature, index} <- Enum.with_index(@panels) do
      [panel] = defs_of(creature)
      tube = Enum.min_by(fields, &flat(&1.position, panel.position))
      {:ok, %{nodes: [_, from | _]}} = Store.get_spline(AutomatedRepairs.ways()[index])
      assert flat([from.position0, 0, from.position2], tube.position) < 0.1
    end
  end

  test "its pace is its model's run times its own multiplier" do
    {:ok, creature} = Store.get_creature_full(@construct)
    run = Store.get_model_run_speed(creature.creature2ModelInfoId)

    assert_in_delta AutomatedRepairs.speed(),
                    run * CreatureProperties.own_value(@construct, 100),
                    0.01
  end

  test "the script is bound to the quest" do
    assert Enum.any?(Registry.lookup(:quest, @quest), &match?({AutomatedRepairs, _}, &1))
  end

  test "a used panel takes down its own field, and its construct flies off and is gone" do
    id = 78_400 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: [0, 0, 0, 0, 0],
      reset: nil
    })

    zone =
      start_zone(
        world_id: 1387,
        instance_id: 872_000 + System.unique_integer([:positive]),
        scripts: [{:quest, [@quest], AutomatedRepairs, nil}],
        load_timeout: 240_000
      )

    player =
      enter(zone, connection(),
        id: id,
        position: @by_the_first,
        character: [level: 6, faction_id: 166, race: 12],
        health: 5_000_000
      )

    fields = creatures_of(zone, @field, @by_the_first)
    assert length(fields) == 8
    assert down(id, fields) == []
    constructs = fn -> creatures_of(zone, @construct, @by_the_first, 200.0) end
    assert constructs.() == []

    [panel] = creatures_of(zone, hd(@panels), @by_the_first, 10.0)
    Instance.credit_activation(zone, player, panel.entity.guid)
    assert eventually(fn -> constructs.() != [] end, 5_000)

    # The two halves of the tube beside the panel, and no other.
    assert eventually(fn -> length(down(id, fields)) == 2 end, 5_000)
    down = down(id, fields)
    assert Enum.all?(down, &(away(&1, panel.entity.position) < 15.0))

    [construct] = constructs.()
    assert construct.spawn_def.only_for == player
    tube = hd(down).entity.position
    unit = construct.entity.guid

    assert eventually(
             fn ->
               case Instance.get_creature(zone, unit) do
                 %{entity: _} = c -> away(c, tube) > 15.0
                 _ -> false
               end
             end,
             15_000
           )

    assert eventually(fn -> constructs.() == [] end, 30_000)
    assert script_errors(zone) == []
  end

  # The fields the client draws down for the player: those that meet the prerequisite of their first look.
  defp down(id, fields) do
    {:ok, %{prerequisiteIdPriority00: gate}} = Store.get_creature_full(@field)
    log = QuestLog.new([MemoryStore.dump(id).quests[@quest]])

    Enum.filter(
      fields,
      &Prerequisite.met?(gate, %{quests: log, checklist_idx: &1.spawn_def.quest_checklist_idx})
    )
  end

  defp away(%{entity: %{position: {x, _, z}}}, {tx, _, tz}),
    do: :math.sqrt((x - tx) ** 2 + (z - tz) ** 2)
end
