defmodule BezgelorWorld.BugReport.ConversationTest do
  @moduledoc """
  The `!bug` conversation as a state machine: every step, every kind of answer, cancel, expiry and
  what the sent draft holds (docs/design/bug-reports.md).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.BugReport.Conversation

  @quests [%{id: 3480, title: "Hunting Nex"}, %{id: 1200, title: "Herbs for Hoodoo"}]
  @challenges [
    %{id: 77, title: "Grinding Up Gronyx", active: true},
    %{id: 47, title: "Supply Run", active: false}
  ]
  @abilities [%{id: 10, name: "Rapid Strike"}, %{id: 11, name: "Kick"}]

  defp ctx(overrides \\ %{}) do
    Map.merge(
      %{
        quests: fn -> @quests end,
        challenges: fn -> @challenges end,
        abilities: fn -> @abilities end,
        target: fn -> %{name: "Pump-Action Rolf"} end
      },
      overrides
    )
  end

  # Feed answers one after another; returns the last {conversation, lines, events} and all events.
  defp talk(answers, ctx \\ ctx(), conv \\ nil, now \\ 1_000) do
    Enum.reduce(answers, {conv, [], []}, fn answer, {conv, _lines, events} ->
      {conv, lines, new_events} = Conversation.handle(conv, answer, ctx, now)
      {conv, lines, events ++ new_events}
    end)
  end

  defp text(lines), do: Enum.join(lines, "\n")

  test "!bug alone starts with the areas, in the order players see them" do
    {conv, lines, []} = talk([""])
    assert conv.step == :area

    areas = lines |> Enum.filter(&String.match?(&1, ~r/^\d\. /))
    assert areas == [
             "1. Quest",
             "2. Combat or an ability",
             "3. An item or a vendor",
             "4. A character in the world (NPC or creature)",
             "5. Housing",
             "6. Crafting",
             "7. PvP or an instance",
             "8. Challenges",
             "9. Something else"
           ]
  end

  test "a number with no conversation starts over; it is not kept as the description" do
    {conv, lines, []} = talk(["3"])
    assert conv.step == :area
    assert conv.description == nil
    assert text(lines) =~ "Let's report a problem"
  end

  describe "the quest path" do
    test "lists the current quests by name, then asks what went wrong" do
      {conv, lines, []} = talk(["", "1"])
      assert conv.step == :quest_pick
      assert text(lines) =~ "1. Hunting Nex"
      assert text(lines) =~ "2. Herbs for Hoodoo"
      assert text(lines) =~ "0. None of these"

      {conv, lines, []} = talk(["2"], ctx(), conv)
      assert conv.step == :quest_issue
      assert conv.quest_id == 1200
      assert text(lines) =~ "An objective didn't count"
      assert text(lines) =~ "The quest didn't appear"
      assert text(lines) =~ "I can't hand it in"
      assert text(lines) =~ "Something else"
    end

    test "quest, problem, one description: sent at once, with its summary" do
      {conv, lines, []} = talk(["", "1", "1", "1"])
      assert conv.step == :describe
      assert text(lines) =~ "in your own words"

      {nil, lines, [{:submit, draft}]} = talk(["I killed five Nex and it still says 0 of 10"], ctx(), conv)
      assert text(lines) =~ "Quest: Hunting Nex"
      assert text(lines) =~ "Problem: An objective didn't count"
      assert text(lines) =~ "You wrote: I killed five Nex and it still says 0 of 10"
      refute text(lines) =~ "/c bug yes"

      assert draft == %{
               area: :quest,
               issue: :didnt_count,
               quest_id: 3480,
               challenge_id: nil,
               ability_id: nil,
               description: "I killed five Nex and it still says 0 of 10"
             }
    end

    test "each problem maps to its key" do
      for {n, key} <- [{"1", :didnt_count}, {"2", :didnt_appear}, {"3", :cant_hand_in}, {"4", :other}] do
        {nil, _, [{:submit, draft}]} = talk(["", "1", "1", n, "words"])
        assert draft.issue == key
      end
    end

    test "a quest name works as an answer, and 0 means none of the listed quests" do
      {conv, _, _} = talk(["", "quest", "herbs"])
      assert conv.quest_id == 1200 and conv.step == :quest_issue

      {conv, _, _} = talk(["", "1", "0"])
      assert conv.quest_id == nil and conv.step == :quest_issue
    end

    test "with no current quests it goes straight to what went wrong" do
      {conv, lines, []} = talk(["", "1"], ctx(%{quests: fn -> [] end}))
      assert conv.step == :quest_issue
      assert text(lines) =~ "You don't have any quests right now"
    end
  end

  describe "the combat path" do
    test "shows the recent abilities and the current target" do
      {conv, lines, []} = talk(["", "2"])
      assert conv.step == :ability_pick
      assert text(lines) =~ "Your target right now: Pump-Action Rolf"
      assert text(lines) =~ "1. Rapid Strike"
      assert text(lines) =~ "2. Kick"

      {nil, lines, [{:submit, draft}]} = talk(["2", "Kick did no damage to the dummy"], ctx(), conv)
      assert draft.ability_id == 11
      assert text(lines) =~ "Ability: Kick"
    end

    test "without recent abilities it asks for the description (and still shows the target)" do
      {conv, lines, []} = talk(["", "2"], ctx(%{abilities: fn -> [] end}))
      assert conv.step == :describe
      assert text(lines) =~ "Your target right now: Pump-Action Rolf"
    end
  end

  describe "the challenge path" do
    test "the numbered choice still identifies the same challenge after it ends" do
      {conv, lines, []} = talk(["", "8"])
      assert conv.step == :challenge_pick
      assert "1. Grinding Up Gronyx (active)" in lines
      assert "2. Supply Run" in lines
      assert "0. None of these" in lines

      expired = ctx(%{challenges: fn -> [] end})
      {nil, lines, [{:submit, draft}]} = talk(["1", "I got no reward"], expired, conv)
      assert draft.area == :challenge
      assert draft.challenge_id == 77
      assert draft.quest_id == nil and draft.issue == nil
      assert draft.description == "I got no reward"
      assert "Challenge: Grinding Up Gronyx" in lines
    end

    test "a title match selects an inactive challenge and keeps the original description" do
      {nil, _, [{:submit, draft}]} = talk(["The timer stopped", "challenges", "supply"])
      assert draft.challenge_id == 47
      assert draft.description == "The timer stopped"
    end

    test "zero skips the choice and keeps words typed at the picker" do
      {nil, _, [{:submit, draft}]} = talk(["", "challenge", "My challenge never appeared", "0"])
      assert draft.area == :challenge
      assert draft.challenge_id == nil
      assert draft.description == "My challenge never appeared"
    end

    test "empty or unavailable choices go straight to the description" do
      for choices <- [fn -> [] end, fn -> exit(:noproc) end] do
        {conv, _, []} = talk(["", "8"], ctx(%{challenges: choices}))
        assert conv.step == :describe and conv.area == :challenge
        assert conv.challenge_id == nil
      end
    end
  end

  describe "the other areas" do
    test "NPC: shows the target, then asks for words" do
      {conv, lines, []} = talk(["", "4"])
      assert conv.step == :describe
      assert text(lines) =~ "Your target right now: Pump-Action Rolf"
    end

    for {n, area} <- [
          {"3", :item},
          {"5", :housing},
          {"6", :crafting},
          {"7", :pvp_instance},
          {"9", :other}
        ] do
      test "#{area} goes to the description" do
        {conv, _, []} = talk(["", unquote(n)])
        assert conv.area == unquote(area)
        assert conv.step == :describe
      end
    end

    test "a keyword answers the area question" do
      {conv, _, _} = talk(["", "housing"])
      assert conv.area == :housing
    end
  end

  describe "free text" do
    test "!bug <text> from nothing keeps the words and asks the area; the description step is then skipped" do
      {conv, lines, []} = talk(["the vendor ate my money"])
      assert conv.step == :area
      assert conv.description == "the vendor ate my money"
      assert text(lines) =~ "I kept your words"

      {nil, lines, [{:submit, draft}]} = talk(["3"], ctx(), conv)
      assert draft.area == :item
      assert text(lines) =~ "You wrote: the vendor ate my money"
    end

    test "text where a number is expected is kept, and the options are shown again" do
      {conv, lines, []} = talk(["", "1", "my quest log is empty"])
      assert conv.step == :quest_pick
      assert conv.description == "my quest log is empty"
      assert text(lines) =~ "I kept your words"
      assert text(lines) =~ "1. Hunting Nex"
    end

    # Bug report 5: "!bug <words>", "!bug 2" (combat), then "!bug yes" at the ability list
    # replaced the words with "yes", and the next answers sent a report saying only "yes".
    test "yes or no where a number is expected is not kept; the words stay and the list is shown again" do
      {conv, _, []} = talk(["my combo stopped after the second hit", "2"])
      assert conv.step == :ability_pick

      for answer <- ["yes", "Yes", "ok", "send", "y", "no"] do
        {conv2, lines, []} = talk([answer], ctx(), conv)
        assert conv2.step == :ability_pick
        assert conv2.description == "my combo stopped after the second hit"
        assert text(lines) =~ "Nothing is sent yet"
        assert text(lines) =~ "1. Rapid Strike"
      end

      # The real flow afterwards: pick an ability, and the words sent are the player's.
      {nil, _, [{:submit, draft}]} = talk(["yes", "1"], ctx(), conv)
      assert draft.description == "my combo stopped after the second hit"
      assert draft.ability_id == 10
    end

    test "yes at the area or quest steps does not touch the words either" do
      {conv, lines, []} = talk(["the vendor ate my money", "yes"])
      assert conv.step == :area
      assert conv.description == "the vendor ate my money"
      assert text(lines) =~ "Nothing is sent yet"

      {conv, _, []} = talk(["", "1", "yes"])
      assert conv.step == :quest_pick
      assert conv.description == nil
    end

    test "yes at the description step is not a description" do
      {conv, lines, []} = talk(["", "9", "yes"])
      assert conv.step == :describe
      assert conv.description == nil
      assert text(lines) =~ "Nothing is sent yet"
    end

    test "the description is cut at the client window's 500 characters and cleaned of control characters" do
      {nil, _, [{:submit, draft}]} = talk(["", "9", String.duplicate("a", 600) <> "\n\tb"])
      assert String.length(draft.description) == 500
      {nil, _, [{:submit, draft}]} = talk(["", "9", "line one\nline\ttwo"])
      assert draft.description == "line one line two"
    end
  end

  describe "ending it" do
    test "cancel stops at any step, says nothing was sent, and reports the step" do
      for steps <- [[""], ["", "1"], ["", "1", "1", "1"], ["", "2"], ["", "8"]] do
        {conv, _, _} = talk(steps)
        {nil, lines, [{:cancelled, :cancelled, step}]} = Conversation.handle(conv, "cancel", ctx(), 1_000)
        assert text(lines) =~ "Nothing was sent"
        assert step == conv.step
      end
    end

    test "cancel with nothing in progress" do
      assert {nil, ["There is no report in progress."], []} = Conversation.handle(nil, "cancel", ctx(), 1)
    end

    test "'yes' with nothing to send does not file anything" do
      assert {nil, [line], []} = Conversation.handle(nil, "yes", ctx(), 1)
      assert line =~ "nothing to send"
    end

    test "a conversation left alone for ten minutes expires; the next words start a new one" do
      {conv, _, _} = talk(["", "1"], ctx(), nil, 0)

      {fresh, lines, events} = Conversation.handle(conv, "", ctx(), Conversation.ttl_ms() + 1)
      assert fresh.step == :area
      assert hd(lines) =~ "timed out"
      assert events == [{:cancelled, :expired, :quest_pick}]
    end

    test "answering inside the time limit refreshes it" do
      {conv, _, _} = talk(["", "1"], ctx(), nil, 0)
      {conv, _, _} = Conversation.handle(conv, "1", ctx(), Conversation.ttl_ms() - 1)
      assert conv.at == Conversation.ttl_ms() - 1
      {_conv, _, events} = Conversation.handle(conv, "1", ctx(), Conversation.ttl_ms() * 2 - 5)
      assert events == []
    end

    test "a bare !bug in the middle repeats the current question" do
      {conv, first, _} = talk(["", "1"])
      {_, again, []} = Conversation.handle(conv, "", ctx(), 2_000)
      assert again == first
    end
  end

  describe "a link in the player's words (#2162)" do
    @clip "https://youtu.be/sDxx7oS1jg0?t=1899"

    test "stays when later words take the place of the first ones" do
      {nil, _, [{:submit, draft}]} = talk([@clip, "1", "the crate stands on the mine path", "1", "1"])
      assert draft.description == "the crate stands on the mine path " <> @clip

      {nil, _, [{:submit, draft}]} = talk(["", "1", "see #{@clip} please", "1", "#{@clip} the crate", "1"])
      assert draft.description == "#{@clip} the crate"
    end

    test "stays at the end of a description that is too long, whose words are cut instead" do
      {nil, _, [{:submit, draft}]} = talk(["", "9", String.duplicate("a", 600) <> " " <> @clip])
      assert String.length(draft.description) == 500
      assert String.ends_with?(draft.description, "aaa " <> @clip)
    end

    test "is cut itself only when it is longer than a whole description" do
      {nil, _, [{:submit, draft}]} = talk(["", "9", "https://example.org/" <> String.duplicate("a", 600)])
      assert String.length(draft.description) == 500
    end
  end

  test "a crashing or missing source of quests does not break the conversation" do
    {conv, lines, []} = talk(["", "1"], ctx(%{quests: fn -> raise "database down" end}))
    assert conv.step == :quest_issue
    assert text(lines) =~ "You don't have any quests right now"
  end

  test "wording is plain: no developer words in anything the player reads" do
    {_, lines, _} = talk(["", "1", "1", "1", "text"])
    all = Enum.join(lines, " ") <> Enum.join(Conversation.prompt(%Conversation{step: :area}), " ")
    refute all =~ ~r/\b(json|bead|nil|exception|genserver|ets|stacktrace)\b/i
  end
end
