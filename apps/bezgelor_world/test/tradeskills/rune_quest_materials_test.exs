defmodule BezgelorWorld.Tradeskills.RuneQuestMaterialsTest.CountingStore do
  @moduledoc false
  @behaviour BezgelorWorld.Quest.Store

  alias BezgelorWorld.Quest.MemoryStore

  @impl true
  def load(character_id) do
    Process.put(:rune_quest_store_loads, (Process.get(:rune_quest_store_loads) || 0) + 1)
    MemoryStore.load(character_id)
  end

  @impl true
  defdelegate save_quest(character_id, quest), to: MemoryStore
  @impl true
  defdelegate delete_quest(character_id, quest_id), to: MemoryStore
  @impl true
  defdelegate complete_quest(character_id, quest), to: MemoryStore
  @impl true
  defdelegate save_experience(character_id, total_xp, level, rest_bonus_xp), to: MemoryStore
  @impl true
  defdelegate add_currency(character_id, currency_type, amount), to: MemoryStore
  @impl true
  defdelegate add_account_currency(account_id, currency_id, amount, details), to: MemoryStore
end

defmodule BezgelorWorld.Tradeskills.RuneQuestMaterialsTest do
  @moduledoc """
  Basic Rune Crafting (9097 in Thayd, 9101 in Illium): while its rune step is open, a runecrafting craft that would
  leave less than the step's Lesser Life Rune: Health needs is refused with a chat line, and nothing is taken. In
  every other case nothing changes (GitHub #1808).
  """
  use BezgelorDb.DataCase

  alias BezgelorData.{Store, Tradeskills}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.{GroupRun, Inventory, SupplySatchel}
  alias BezgelorWorld.Crafting.QuestMaterials
  alias BezgelorWorld.Handler.TradeskillHandler
  alias BezgelorWorld.Quest.{DbStore, MemoryStore}
  alias BezgelorWorld.Tradeskills, as: TS

  @quests [9_097, 9_101]
  # The set the quest before it hands out: 2 x 78093 and 1 x 78096
  @sign 78_093
  @fragment 78_096
  @quest_rune 3526
  @same_cost 3527
  @fragment_only 3516
  @message "These materials are needed for the Lesser Life Rune: Health of Basic Rune Crafting. Make that rune before others."
  @warning "The Lesser Life Rune: Health of Basic Rune Crafting needs these materials. Craft again if you want to use them anyway."

  @accepted 1
  @achieved 2
  @completed 3
  @ignored 7

  # A fresh character at level 50 with the quest step open in the state given (`nil` for no quest).
  defp fresh(quest, state \\ @accepted) do
    {_account, character} = account_with_character()
    cid = character.id
    TS.enter_world(cid, 50)
    on_exit(fn -> MemoryStore.reset(cid) end)

    if quest && state do
      MemoryStore.save_quest(cid, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: [0],
        reset: nil
      })
    end

    {cid, character}
  end

  defp give(cid, item_id, n) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, n, :quest)
    {:ok, _} = Inventory.commit(model)
    :ok
  end

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  defp set(cid) do
    give(cid, @sign, 2)
    give(cid, @fragment, 1)
  end

  defp ctx(character, session \\ %{}),
    do: %{
      character: %{id: character.id, name: character.name, level: 50},
      session: session,
      station_check: fn _, _, _ -> true end
    }

  defp save(cid, quest, state) do
    MemoryStore.save_quest(cid, %{id: quest, state: state, flags: 2, objectives: [0], reset: nil})
  end

  defp fresh_side(faction) do
    {_account, character} = account_with_character(%{race: 1, faction_id: faction})
    cid = character.id
    TS.enter_world(cid, 50)
    on_exit(fn -> MemoryStore.reset(cid) end)
    {cid, character}
  end

  defp craft(ctx, schematic_id, n) do
    assert {:ok, packets} =
             TradeskillHandler.run(ctx, :client_crafting_craft_item_auto_craft, %{
               spellcast_id: 1,
               station_unit_id: 1,
               schematic_id: schematic_id,
               count: n
             })

    packets
  end

  defp run_craft(ctx, schematic_id, n) do
    assert {:ok, packets} =
             TradeskillHandler.run(ctx, :client_crafting_craft_item_auto_craft, %{
               spellcast_id: 1,
               station_unit_id: 1,
               schematic_id: schematic_id,
               count: n
             })

    packets
  end

  defp warned?(packets, schematic_id) do
    assert [%P.ServerCraftingFinish{pass: false, schematic_id: ^schematic_id}, chat] = packets
    assert %ServerChat{text: @warning} = chat
  end

  defp refused?(packets, schematic_id) do
    assert [%P.ServerCraftingFinish{pass: false, schematic_id: ^schematic_id}, chat] = packets
    assert %ServerChat{text: @message} = chat
  end

  defp passed?(packets) do
    assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: true}, &1))
    refute Enum.any?(packets, &match?(%ServerChat{}, &1))
  end

  test "with the step open and one set, another rune is refused, 3516 too, and the quest's rune goes through" do
    for quest <- @quests do
      {cid, character} = fresh(quest)
      set(cid)

      packets = craft(ctx(character), @same_cost, 1)
      refused?(packets, @same_cost)
      assert count(cid, @sign) == 2
      assert count(cid, @fragment) == 1
      assert SupplySatchel.count(SupplySatchel.load(cid), @sign) == 0

      for {item, n} <- Tradeskills.materials(Tradeskills.schematic(@fragment_only)),
          item != @fragment,
          do: give(cid, item, n)

      packets = craft(ctx(character), @fragment_only, 1)
      refused?(packets, @fragment_only)
      assert count(cid, @sign) == 2
      assert count(cid, @fragment) == 1

      {cid, character} = fresh(quest)
      set(cid)

      passed?(craft(ctx(character), @quest_rune, 1))
      assert count(cid, 78_250) == 1
    end
  end

  test "with two sets, one craft goes through and the next is refused; two at once are refused" do
    for quest <- @quests do
      {cid, character} = fresh(quest)
      give(cid, @sign, 4)
      give(cid, @fragment, 2)

      passed?(craft(ctx(character), @same_cost, 1))
      refused?(craft(ctx(character), @same_cost, 1), @same_cost)

      {cid, character} = fresh(quest)
      give(cid, @sign, 4)
      give(cid, @fragment, 2)

      refused?(craft(ctx(character), @same_cost, 2), @same_cost)
      assert count(cid, @sign) == 4
      assert count(cid, @fragment) == 2
    end
  end

  test "with a live server's quest store: a step just accepted counts at once, and is over once its rune is made" do
    GroupRun.db_store!()

    for quest <- @quests do
      {cid, character} = fresh(nil)
      set(cid)
      saved = %{id: quest, state: @accepted, flags: 2, objectives: [0], reset: nil}

      DbStore.save_quest(cid, saved)
      refused?(craft(ctx(character), @same_cost, 1), @same_cost)
      passed?(craft(ctx(character), @quest_rune, 1))

      DbStore.save_quest(cid, %{saved | state: @achieved, objectives: [1]})
      set(cid)
      passed?(craft(ctx(character), @same_cost, 1))
    end
  end

  test "the set split between bags and satchel counts as one" do
    for quest <- @quests do
      {cid, character} = fresh(quest)

      {satchel, _, _} = SupplySatchel.add(SupplySatchel.load(cid), @sign, 2)
      BezgelorDb.Tradeskills.put_satchel(cid, satchel)
      give(cid, @fragment, 1)

      refused?(craft(ctx(character), @same_cost, 1), @same_cost)
      assert SupplySatchel.count(SupplySatchel.load(cid), @sign) == 2
    end
  end

  # The character has no fragment here: an incomplete set is kept too
  test "a rune that uses the sign but not the fragment is refused with 1 sign to spare and goes with 2" do
    rc = Tradeskills.id(:runecrafting)

    recipe =
      Enum.find(Store.list(:tradeskill_schematics), fn s ->
        s.tradeSkillId == rc and
          Enum.any?(Tradeskills.materials(s), fn {item, _} -> item == @sign end) and
          not Enum.any?(Tradeskills.materials(s), fn {item, _} -> item == @fragment end)
      end)

    assert recipe
    need = Map.new(Tradeskills.materials(recipe))

    for {spare, refused} <- [{1, true}, {2, false}], quest <- @quests do
      {cid, character} = fresh(quest)

      for {item, n} <- Map.to_list(need) do
        give(cid, item, if(item == @sign, do: n + spare, else: n))
      end

      packets = craft(ctx(character), recipe.id, 1)

      if refused,
        do: refused?(packets, recipe.id),
        else: passed?(packets)
    end
  end

  test "a rune recipe that shares neither material goes through with the step open" do
    rc = Tradeskills.id(:runecrafting)

    recipe =
      Enum.find(Store.list(:tradeskill_schematics), fn s ->
        s.tradeSkillId == rc and Tradeskills.materials(s) != [] and
          not Enum.any?(Tradeskills.materials(s), fn {item, _} -> item in [@sign, @fragment] end)
      end)

    assert recipe

    for quest <- @quests do
      {cid, character} = fresh(quest)
      set(cid)

      for {item, n} <- Tradeskills.materials(recipe), do: give(cid, item, n)

      passed?(craft(ctx(character), recipe.id, 1))
    end
  end

  test "the rule is off with no quest, an achieved, completed or ignored quest, and a removed quest" do
    for quest <- @quests, setup <- [:none, :achieved, :completed, :ignored, :removed] do
      {cid, character} =
        case setup do
          :none ->
            fresh(nil)

          :removed ->
            {cid, character} = fresh(quest)
            MemoryStore.delete_quest(cid, quest)
            {cid, character}

          state ->
            fresh(
              quest,
              Map.fetch!(%{achieved: @achieved, completed: @completed, ignored: @ignored}, state)
            )
        end

      set(cid)
      passed?(craft(ctx(character), @same_cost, 1))
    end
  end

  test "the warning through the handler: holds back once, sets the session mark, and the next craft goes through" do
    for {faction, prequel, quest} <- [{167, 9_096, 9_097}, {166, 9_100, 9_101}] do
      {_account, character} = account_with_character(%{race: 1, faction_id: faction})
      cid = character.id
      TS.enter_world(cid, 50)
      on_exit(fn -> MemoryStore.reset(cid) end)
      save(cid, prequel, @completed)
      set(cid)

      ctx = ctx(character, %{})
      assert {:ok, packets} = TradeskillHandler.run(ctx, :client_crafting_craft_item_auto_craft, %{
        spellcast_id: 1, station_unit_id: 1, schematic_id: @same_cost, count: 1
      })

      assert [%P.ServerCraftingFinish{pass: false, schematic_id: @same_cost}, %ServerChat{text: @warning}] = packets
      assert count(cid, @sign) == 2
      assert count(cid, @fragment) == 1

      # second craft with the mark set goes through
      ctx2 = ctx(character, %{quest_materials_warned: character.id})
      assert {:ok, packets2} = TradeskillHandler.run(ctx2, :client_crafting_craft_item_auto_craft, %{
        spellcast_id: 1, station_unit_id: 1, schematic_id: @same_cost, count: 1
      })
      passed?(packets2)
      assert count(cid, 78_251) == 1

      # accepted after a warning is the refusal as today
      {cid2, character2} = fresh(nil)
      save(cid2, prequel, @completed)
      save(cid2, quest, @accepted)
      set(cid2)
      ctx3 = %{
        character: %{id: character2.id, name: character2.name, level: 50},
        session: %{quest_materials_warned: character2.id},
        station_check: fn _, _, _ -> true end
      }
      assert {:ok, packets3} = TradeskillHandler.run(ctx3, :client_crafting_craft_item_auto_craft, %{
        spellcast_id: 1, station_unit_id: 1, schematic_id: @same_cost, count: 1
      })
      refused?(packets3, @same_cost)
    end
  end

  test "before acceptance the warning through the handler holds back the first craft, takes nothing, and the marked session goes through" do
    for {faction, prequel, _quest} <- [{167, 9_096, 9_097}, {166, 9_100, 9_101}] do
      {cid, character} = fresh_side(faction)
      save(cid, prequel, @completed)
      set(cid)

      packets = run_craft(ctx(character, %{}), @same_cost, 1)
      warned?(packets, @same_cost)
      assert count(cid, @sign) == 2
      assert count(cid, @fragment) == 1
      assert count(cid, 78_251) == 0

      # (the mark of another character on the same connection counts for nothing)
      warned?(run_craft(ctx(character, %{quest_materials_warned: cid + 1}), @same_cost, 1), @same_cost)
      passed?(run_craft(ctx(character, %{quest_materials_warned: character.id}), @same_cost, 1))
      assert count(cid, 78_251) == 1
    end
  end

  test "before acceptance two sets go through without a line and the rune asked for is free" do
    {cid, character} = fresh_side(167)
    save(cid, 9_096, @completed)
    give(cid, @sign, 4)
    give(cid, @fragment, 2)
    passed?(run_craft(ctx(character, %{}), @same_cost, 1))

    {cid, character} = fresh_side(167)
    save(cid, 9_096, @completed)
    set(cid)
    passed?(run_craft(ctx(character, %{}), @quest_rune, 1))
    assert count(cid, 78_250) == 1
  end

  test "before acceptance there is no line before the quest before is handed in, nor for a completed or ignored step" do
    for state <- [nil, 9_096] do
      {cid, character} = fresh_side(167)
      if state, do: save(cid, state, @accepted)
      set(cid)
      passed?(run_craft(ctx(character, %{}), @same_cost, 1))
    end

    for state <- [@completed, @ignored] do
      {cid, character} = fresh_side(167)
      save(cid, 9_096, @completed)
      save(cid, 9_097, state)
      set(cid)
      passed?(run_craft(ctx(character, %{}), @same_cost, 1))
    end
  end

  test "an abandoned quest before acceptance warns, and an accepted step after a warning is still refused" do
    {cid, character} = fresh_side(167)
    save(cid, 9_096, @completed)
    set(cid)
    warned?(run_craft(ctx(character, %{}), @same_cost, 1), @same_cost)

    {cid, character} = fresh_side(167)
    save(cid, 9_096, @completed)
    save(cid, 9_097, @accepted)
    set(cid)
    refused?(run_craft(ctx(character, %{quest_materials_warned: character.id}), @same_cost, 1), @same_cost)
  end

  test "before acceptance too few materials for the craft answers the ordinary fail alone" do
    {cid, character} = fresh_side(167)
    save(cid, 9_096, @completed)
    give(cid, @sign, 1)

    assert [%P.ServerCraftingFinish{pass: false, schematic_id: @same_cost}] =
             run_craft(ctx(character, %{}), @same_cost, 1)
  end

  test "a craft that shares no material loads no quest log" do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Tradeskills.RuneQuestMaterialsTest.CountingStore)

    on_exit(fn ->
      case previous do
        {:ok, store} -> Application.put_env(:bezgelor_world, :quest_store, store)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    rc = Tradeskills.id(:runecrafting)

    recipe =
      Enum.find(Store.list(:tradeskill_schematics), fn s ->
        s.tradeSkillId == rc and Tradeskills.materials(s) != [] and
          not Enum.any?(Tradeskills.materials(s), fn {item, _} -> item in [@sign, @fragment] end)
      end)

    assert recipe
    {cid, character} = fresh_side(167)
    save(cid, 9_096, @completed)
    set(cid)
    for {item, n} <- Tradeskills.materials(recipe), do: give(cid, item, n)
    Process.put(:rune_quest_store_loads, 0)
    passed?(run_craft(ctx(character, %{}), recipe.id, 1))
    assert Process.get(:rune_quest_store_loads) == 0
  end

  test "too few materials for 3527 answers the fail alone, as before" do
    for quest <- @quests do
      {cid, character} = fresh(quest)
      give(cid, @sign, 1)

      assert [%P.ServerCraftingFinish{pass: false, schematic_id: @same_cost}] =
               craft(ctx(character), @same_cost, 1)
    end
  end

  describe "decide/4 before the step is accepted" do
    test "warns once for each side when the quest before is handed in and its set would be used up" do
      for {faction, prequel, quest} <- [{167, 9_096, 9_097}, {166, 9_100, 9_101}] do
        {cid, _character} = fresh_side(faction)
        save(cid, prequel, @completed)
        set(cid)
        schematic = Tradeskills.schematic(@same_cost)

        assert {:warn, :quest_materials_warning} = QuestMaterials.decide(cid, schematic, 1, false)
        assert :ok = QuestMaterials.decide(cid, schematic, 1, true)

        # The other side's quest does not warn.
        {other, _} = fresh_side(if(faction == 167, do: 166, else: 167))
        save(other, prequel, @completed)
        set(other)
        assert :ok = QuestMaterials.decide(other, schematic, 1, false)
        save(other, quest, @accepted)
        assert {:error, :quest_materials} = QuestMaterials.decide(other, schematic, 1, false)
      end
    end

    test "with two sets nothing is warned about; the rune the step asks for is free" do
      for _quest <- @quests do
        {cid, _character} = fresh_side(167)
        save(cid, 9_096, @completed)
        give(cid, @sign, 4)
        give(cid, @fragment, 2)

        assert :ok = QuestMaterials.decide(cid, Tradeskills.schematic(@same_cost), 1, false)

        {cid, _character} = fresh_side(167)
        save(cid, 9_096, @completed)
        set(cid)

        assert :ok = QuestMaterials.decide(cid, Tradeskills.schematic(@quest_rune), 1, false)
      end
    end

    test "no warning before the quest before is handed in, and none once the step is accepted, achieved, completed or ignored" do
      for state <- [nil, @accepted, @achieved] do
        {cid, _character} = fresh_side(167)
        if state, do: save(cid, 9_096, state)
        set(cid)

        assert :ok = QuestMaterials.decide(cid, Tradeskills.schematic(@same_cost), 1, false)
      end

      for state <- [@accepted, @achieved, @completed, @ignored] do
        {cid, _character} = fresh_side(167)
        save(cid, 9_096, @completed)
        save(cid, 9_097, state)
        set(cid)

        expected = if state == @accepted, do: {:error, :quest_materials}, else: :ok
        assert ^expected = QuestMaterials.decide(cid, Tradeskills.schematic(@same_cost), 1, false)
      end
    end

    test "an abandoned quest counts as not accepted and warns again" do
      {cid, _character} = fresh_side(167)
      save(cid, 9_096, @completed)
      MemoryStore.delete_quest(cid, 9_097)
      set(cid)

      assert {:warn, :quest_materials_warning} =
               QuestMaterials.decide(cid, Tradeskills.schematic(@same_cost), 1, false)
    end

    test "too few materials for the craft answers as before, without a warning" do
      {cid, _character} = fresh_side(167)
      save(cid, 9_096, @completed)
      give(cid, @sign, 1)

      assert :ok = QuestMaterials.decide(cid, Tradeskills.schematic(@same_cost), 1, false)
    end
  end
end
