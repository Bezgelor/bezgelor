defmodule BezgelorWorld.Zone.GreatDiscoveryTest do
  @moduledoc """
  Player report 2061 (GitHub #1269): "A Great Discovery" (Dominion 8551, Exile 7375) in Flamedancer
  Enclave, Malgrave: "the cracked floor does not break". Its one step (QuestObjective 15226, 13656 for
  the Exile) is EnterZone 1978, Exo-Lab XC42, the quest micro-instance world 1833
  (Map\\Malgrave2ElderCubeMicro). The way there is the Unstable
  Ground (Creature2 36236, a door object) at the step's marker (WorldLocation2 28512). The client offers
  it only with 7375 or 8551 taken (its prerequisiteIdAnimState 16933); its activate spell, Spell4 64956
  "Opening Sinkhole Door", is Activate and SetBusy only. Using it breaks the floor and takes the player into the
  lab (GitHub #2598), where the step is done (`BezgelorWorld.Zone.ExoLabXc42Test`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.UnstableGround
  alias BezgelorWorld.Zone.Instance

  @malgrave 1061
  # Beside the Unstable Ground (spawn at 2227.7, -868.5, 3765.6; its activation reaches 5 m).
  @floor {2228.5, -868.4, 3767.0}
  @floor_creature 36_236
  # The Augmented Bucktooths (35941) 27 m and 36 m away killed the test's player before the 2 s cast
  # ended, so the test lays every unit near the floor down first (`calm/1`).

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp malgrave do
    start_zone(
      world_id: @malgrave,
      instance_id: 800_000 + System.unique_integer([:positive]),
      scripts: [{:creature, [@floor_creature], UnstableGround, nil}]
    )
    |> calm()
  end

  defp calm(zone) do
    for %{entity: %{guid: guid, creature_id: id}} <-
          Instance.creatures_in_range(zone, @floor, 90.0),
        id != @floor_creature do
      :ok = Instance.update_creature(zone, guid, &lay_down/1)
    end

    zone
  end

  defp lay_down(%{ai: %{} = ai} = creature), do: %{creature | ai: %{ai | state: :dead}}
  defp lay_down(creature), do: creature

  defp floor_unit(zone) do
    assert [%{entity: %{guid: guid}} = unit] = creatures_of(zone, @floor_creature, @floor, 5.0)
    {guid, unit}
  end

  defp open?(zone, unit), do: Instance.get_creature(zone, unit)[:door_open] == true

  defp objectives(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  test "the Unstable Ground stands shut on its prop" do
    zone = malgrave()
    {floor, unit} = floor_unit(zone)
    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == 1_966_618
    refute open?(zone, floor)
  end

  # Faction2 166 Dominion, 167 Exile: each side's quest on a character of that side. The client offers the floor with the
  # quest accepted (1), achieved (2) or completed (3): those who did the step while the lab could not be entered have it
  # behind them, and still need the way in for the next quests.
  for {side, quest, faction} <- [{"Dominion", 8551, 166}, {"Exile", 7375, 167}],
      {state, done} <- [{1, 0}, {2, 1}, {3, 1}] do
    test "using the Unstable Ground breaks the floor and takes a #{side} player with quest state #{state} into the lab",
         %{id: id} do
      MemoryStore.save_quest(id, %{
        id: unquote(quest),
        state: unquote(state),
        flags: 2,
        objectives: [unquote(done)],
        reset: nil
      })

      zone = malgrave()
      {floor, _unit} = floor_unit(zone)

      guid =
        enter(zone, connection(),
          id: id,
          position: @floor,
          character: [level: 45, faction_id: unquote(faction)],
          health: 10_000
        )

      collect_packets(200)

      # ClientActivateUnitCast: Spell4 64956 has a 2 s cast and no prompt.
      Instance.activate_unit(zone, guid, floor, :cast, 1)

      # The floor breaks first; the player falls, and goes two seconds later.
      assert wait_until(fn -> open?(zone, floor) end, 8_000)
      refute_received {:teleport_to, _}

      # Into an instance of their own, to where its data starts.
      assert_receive {:teleport_to, %{world_id: 1833, position: :entrance, instance: %{}}}, 5_000

      # The step is EnterZone: nothing is done out here, so one who is refused has lost nothing.
      assert objectives(id, unquote(quest)) == [unquote(done)]
      refute_receive {:teleport_to, _}, 500
    end
  end

  test "who left or died before that is not taken in; the others who used it are", %{id: id} do
    [gone, dead] = [id + 500_000, id + 600_000]
    on_exit(fn -> Enum.each([gone, dead], &MemoryStore.reset/1) end)
    zone = malgrave()
    {floor, _unit} = floor_unit(zone)

    [stays, leaves, dies] =
      for one <- [id, gone, dead] do
        MemoryStore.save_quest(one, %{id: 7375, state: 1, flags: 2, objectives: [0], reset: nil})

        enter(zone, connection(),
          id: one,
          position: @floor,
          character: [level: 45, faction_id: 167],
          health: 10_000
        )
      end

    for player <- [stays, leaves, dies], do: Instance.activate_unit(zone, player, floor, :cast, 1)
    assert wait_until(fn -> open?(zone, floor) end, 8_000)
    Instance.leave(zone, leaves)
    assert {:ok, :killed} = Instance.death_admin(zone, dies, :kill)

    assert_receive {:teleport_to, %{world_id: 1833}}, 5_000
    refute_receive {:teleport_to, _}, 1_000
  end

  test "the script is bound to the Unstable Ground, which stays open 30 s" do
    assert {UnstableGround, nil} in BezgelorWorld.Script.Registry.lookup(
             :creature,
             @floor_creature
           )

    assert UnstableGround.open_ms() == 30_000
  end
end
