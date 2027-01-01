defmodule BezgelorWorld.Scripts.ObjectPanelsTest do
  @moduledoc """
  The objects that show the player who uses them a story panel (`BezgelorWorld.ObjectPanels`,
  `designed_object_panels.json`). Report 3713 (GitHub #3317): the four signs of the Housing of the Future exhibit
  counted for their quest and showed nothing.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.ObjectPanels
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.ClientSideInteractions

  @moduletag timeout: 120_000

  @activate_effect 7

  # {world, quest, faction, [{sign, its position, its text}]}: Zen Pond, Power Generator, Windmill, Storage Unit, in
  # the order of the recording. The texts are StoryPanel 2291, 2292, 2294 and 2293: window 1, 10 s, style 1 (paper).
  @exhibits [
    {51, 9160, 167,
     [
       {54_400, {4078.783, -818.9699, -1653.37}, 518_808},
       {54_403, {4093.528, -818.9697, -1629.719}, 518_820},
       {54_401, {4066.41, -818.9699, -1613.534}, 519_129},
       {54_404, {4051.468, -818.9697, -1637.125}, 518_830}
     ]},
    {22, 9159, 166,
     [
       {65_296, {-3309.436, -903.7229, -859.9409}, 518_808},
       {65_298, {-3329.727, -903.7228, -879.0459}, 518_820},
       {65_297, {-3307.637, -903.723, -901.6152}, 519_129},
       {65_299, {-3287.171, -903.7228, -882.6173}, 518_830}
     ]}
  ]

  for {world, quest, faction, signs} <- @exhibits do
    test "world #{world}: each sign of the exhibit shows its text and counts for quest #{quest}" do
      signs = unquote(Macro.escape(signs))

      id = 74_000 + System.unique_integer([:positive])
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: unquote(quest),
        state: 1,
        flags: 2,
        objectives: [1, 1, 0, 0],
        reset: nil
      })

      zone = start_zone(world_id: unquote(world), instance_id: id, scripts: bindings(signs))
      [{_, start, _} | _] = signs

      player =
        enter(zone, connection(),
          id: id,
          position: beside(start),
          character: [level: 15, faction_id: unquote(faction)]
        )

      for {{sign, at, text}, n} <- Enum.with_index(signs, 1) do
        [%{entity: %{guid: unit}}] = creatures_of(zone, sign, at, 1.0)
        near = beside(at)
        Instance.player_moved(zone, player, near, {Telegraph.angle_to(near, at), 0.0, 0.0})
        Instance.activate_unit(zone, player, unit, :cast, n)

        # The panel before it is closed first, or its time would close this one (`ServerStoryPanelHide`).
        assert await_packet(:server_story_panel_hide, 5_000) == <<>>

        assert panel(text, 1, 10_000, 1) ==
                 await_packet(:server_story_panel_custom_show, 5_000)

        assert eventually(fn -> signs_read(id, unquote(quest)) == n end, 4_000)
      end

      assert script_errors(zone) == []
    end
  end

  # "Find Radiant Scout Bagum" (QuestObjective 10344 of "Into the Woods", 6649) is a talk, which the client sends as
  # an interaction, not as the cast of his activate spell.
  test "a player who talks to Radiant Scout Bagum reads his last words" do
    id = 74_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    objectives = [1, 1, 0, 0]
    log = %{id: 6649, state: 1, flags: 2, objectives: objectives, reset: nil}
    MemoryStore.save_quest(id, log)
    at = {-2064.705, -717.1528, -3070.982}

    zone = start_zone(world_id: 22, instance_id: id, scripts: bindings([{30_779, at, nil}]))

    player =
      enter(zone, connection(),
        id: id,
        position: beside(at),
        character: [level: 12, faction_id: 166]
      )

    [%{entity: %{guid: bagum}}] = creatures_of(zone, 30_779, at, 1.0)
    Instance.entity_interact(zone, player, bagum)

    assert panel(265_407, 1, 5_000, 0) == await_packet(:server_story_panel_custom_show, 5_000)

    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, 6649, :objectives]) == [1, 1, 1, 0] end,
             4_000
           )
  end

  test "every object of the file is one the client lets a player use, and has one record" do
    panels = ObjectPanels.all()
    assert length(panels) >= 36
    assert Enum.uniq_by(panels, & &1.creature_id) == panels

    for p <- panels do
      assert {:ok, creature} = Store.get_creature_full(p.creature_id), p.name
      [spell4_id | _] = ClientSideInteractions.activate_spells(creature, nil)

      assert Enum.any?(
               Store.get_spell4_effects(spell4_id),
               &(&1.effectType == @activate_effect)
             ),
             "#{p.name}: spell #{spell4_id} does not activate it"

      assert {:ok, text} = BezgelorData.get_text(p.text_id)
      assert text != ""
      assert p.window in 1..8 and p.duration_ms >= 5_000 and p.style in 0..7, p.name
      assert p.provenance in ["reference", "derived"], p.name

      assert [{BezgelorWorld.Scripts.ObjectPanels, %{text_id: text_id}}] =
               Registry.lookup(:creature, p.creature_id)

      assert text_id == p.text_id
    end
  end

  # What makes a pair certain: the panel's text names the object. The three whose text has another word for it than
  # the object's name are listed.
  test "a panel's text names its object" do
    other_word = %{
      # Indominar: "This legendary blade"; the Mechari Head: "the Mechari are sentient artificial life forms"; the
      # God-Bone: "this massive femur".
      40_639 => "blade",
      40_640 => "Mechari",
      40_646 => "femur",
      # The EDP Operation Manual: "activate the stations in the following sequence".
      33_451 => "stations"
    }

    for p <- ObjectPanels.all() do
      {:ok, text} = BezgelorData.get_text(p.text_id)
      word = other_word[p.creature_id] || p.name |> String.split([" ", "-"]) |> List.last()

      assert String.downcase(text) =~ word |> String.downcase() |> String.trim_trailing("s"),
             "#{p.name} (#{p.creature_id}): #{text}"
    end
  end

  defp panel(text, window, ms, style),
    do:
      <<text::little-32, 0::little-32, 0, 0::little-32, window::little-32, ms::little-32,
        style::little-32>>

  defp bindings(signs) do
    for {sign, _at, _text} <- signs,
        {module, args} <- Registry.lookup(:creature, sign),
        do: {:creature, [sign], module, args}
  end

  defp beside({x, y, z}), do: {x + 1.5, y, z}

  # "Check out the Housing of the Future displays": the log keeps the count of the signs read.
  defp signs_read(id, quest),
    do: id |> MemoryStore.dump() |> get_in([:quests, quest, :objectives]) |> Enum.at(2)
end
