defmodule BezgelorWorld.Zone.StepBars do
  @moduledoc """
  The action bar a quest step shows its player while they stand near the unit the step is about.

  Training the XAS (4621), step 1, "Demonstrate proper weapon skills to the XAS Researchers" (QuestObjective
  6342): ActionBarShortcutSet 131, the three demonstrations (26541 to 26543), set by Spell4 26544 "Q4621 - Instruct
  XAS - Action Bar", which no client table grants, so the server shows the bar: a planned bar, sent with
  ServerShowActionBar through `BezgelorWorld.Zone.PlayerAuras.action_bar/3`, the packet an ActionBarSet aura
  sends. A bar's `creature` is one Creature2 or a list of them (the researchers are 16950 and 16951), and its `index`
  one step or a list of them: the bar stays while any of them is open.

  Bringing Back the Bounty (6182 and 6472), all three steps: set 263, the Smack 32744 that makes Vicious Vlogg go on
  (`BezgelorWorld.Scripts.BringingBackTheBounty`), which Spell4 32749 "Farside Quest Action Bar - Q6182" sets and no
  client table grants. It is there from the quest's start to its end, so its reach is that of the script's walk.

  A bar is wanted while its quest's step is open (`QuestLog.objective_active?/3`) and a unit of its
  creature is within its reach. It is hidden again when the player leaves that reach, the step is done or
  the quest is no longer held. `plan/4` is checked by the zone on each move of the player and after each
  cast of theirs (`BezgelorWorld.Zone.Instance`). The zone keeps the bar it showed as `:step_bar` in the
  player's info, so a bar is only sent when it changes, and a new session starts with none.

  The slot is the FloatingSpellBar (7), as for an ActionBarSet row whose slot word is 0
  (`BezgelorWorld.Spell.AuraEffects`): 26544's is one, and in the VehicleBar slot (0) the stock ActionBarFrame
  hides the player's own action bar. The reach (20 m) is designed, not client data
  (docs/design/designed-values.md, "Training the XAS").
  """

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{HouseBar, PlayerAuras}

  @bars [
    %{
      quest: 4_621,
      index: 1,
      creature: [16_950, 16_951, 22_025, 22_026, 22_027, 22_028],
      shortcut_set: 7,
      set: 131,
      reach: 20.0
    },
    %{quest: 6_182, index: [0, 1, 2], creature: 28_108, shortcut_set: 7, set: 263, reach: 100.0},
    %{quest: 6_472, index: [0, 1, 2], creature: 28_108, shortcut_set: 7, set: 263, reach: 100.0}
  ]

  @doc """
  The bar a player should see now, and the packets that change the one they see, as
  `{bar_or_nil, outbound}`.

  `near?.(creature_id, reach)` says whether a live unit of the creature is within `reach` of the player.
  `occupied?.(slot)` says whether another source (a vehicle, an ActionBarSet aura, a bot) holds the
  bar slot. The client shows one bar per slot, so a bar is never shown over another source's, and a
  bar is hidden only while the slot is still ours: a source that took the slot after us has its own
  bar up, and a hide would wipe it. In a residence the slot goes back to the house's bar (`Zone.HouseBar`).
  """
  @spec plan(
          non_neg_integer(),
          map(),
          (non_neg_integer(), float() -> boolean()),
          (non_neg_integer() -> boolean())
        ) ::
          {map() | nil, [{:to_player, atom(), binary()}]}
  def plan(guid, info, near?, occupied?) do
    log = Map.get(info, :quests) || QuestLog.new()
    want = Enum.find(@bars, &wanted?(&1, log, near?))
    shown = if want && not occupied?.(want.shortcut_set), do: want
    have = Map.get(info, :step_bar)

    cond do
      shown == have ->
        {have, []}

      true ->
        hide =
          if have && not occupied?.(have.shortcut_set),
            do: [PlayerAuras.action_bar(guid, have.shortcut_set, HouseBar.under(info, have.shortcut_set))],
            else: []

        show =
          if shown, do: [PlayerAuras.action_bar(guid, shown.shortcut_set, shown.set)], else: []

        {shown, hide ++ show}
    end
  end

  @doc """
  The ActionBarShortcutSet the step bar shows in `slot`, or nil. Last of the sources a bar button is
  read from (`Zone.Instance`, `bar_button`).
  """
  @spec shown_bar(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def shown_bar(info, slot) do
    case info && Map.get(info, :step_bar) do
      %{shortcut_set: ^slot, set: set} -> set
      _ -> nil
    end
  end

  defp wanted?(bar, log, near?) do
    Enum.any?(List.wrap(bar.index), &QuestLog.objective_active?(log, bar.quest, &1)) and
      Enum.any?(List.wrap(bar.creature), &near?.(&1, bar.reach))
  end
end
