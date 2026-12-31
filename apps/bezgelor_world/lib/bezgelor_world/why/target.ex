defmodule BezgelorWorld.Why.Target do
  @moduledoc """
  What can be said about the unit the player has targeted (`/c why` with a target,
  docs/design/player-commands.md), from what the server knows:

    * **A quest giver**: the quests it offers that the player cannot take, and why
      (`BezgelorWorld.Why.Quest`), and the quests of the log it receives that cannot be handed in.
    * **A creature that cannot be attacked**: the faction rule the server's spells use
      (the player's view, `BezgelorWorld.Faction.units_hostile?/2`: hostile, or neutral and neither a quest giver or
      vendor nor one of a local faction the player is at peace with), and a
      creature that is evading (running back to its spot, out of the fight).
    * **A unit that cannot be used**: the Prerequisite.tbl entries the client checks before
      activating it (Creature2 `prerequisiteIdActivateSpell00..03`), explained by
      `BezgelorWorld.Why.Prereq`. The server does not enforce these; the client does, and this
      says what it is waiting for. Where the entry's meaning is unknown, it says so.
    * **A unit the client offers nothing on**: its Creature2 `prerequisiteIdAnimState`. The
      client (WildStar64.exe) sets the unit's state from it when it rebuilds the unit's
      activations (0x14046c4d0: 2 when the entry holds for the player, 1 when it does not) and,
      at 1, returns from the builder (0x140479560) before adding any activation: no use, no
      talk, no path or door click, only targeting. The entry is evaluated for the player
      (0x14049bf10 passes the player unit). "Rowsdower at Stake" (7000, Celestion): the
      Rowsdowers (33385) carry entry 18, base faction Dominion, so an Exile (every holder of the
      quest in production) can select them but never pet them. Reported only when the server's
      evaluator decides the entry fails; an entry it cannot read adds nothing.
    * **A dead creature with no loot for the player**: whether its loot belongs to another
      party (the first player to hit a tough creature tags it).
    * **A unit a quest ability of the player's is for** (`BezgelorWorld.Quest.ZoneAbilities`),
      said first: the button on the quest tracker uses it whatever its own click says
      ("Rowsdower Roundup" on a wild Rowsdower of "Rowsdower at Stake" 7000), or that it does
      not work on one friendly already, as one it has rounded up is
      (`BezgelorWorld.Quest.ZoneAbilities.friendly_spent?/1`).

  Pure over the snapshot. `explain/1` returns
  `%{name, findings: [%{kind: :blocked | :info | :unknown, text}], quest_ids: [integer]}`;
  no `:blocked` and no `:unknown` finding means nothing is wrong that the server can see.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Abilities, Info, ObjectiveRules, QuestLog, Relations, ZoneAbilities}
  alias BezgelorWorld.Why.{Prereq, Quest}

  @giver_keys for i <- 0..24, do: :"questIdGiven#{String.pad_leading(Integer.to_string(i), 2, "0")}"
  @receiver_keys for i <- 0..24, do: :"questIdReceive#{String.pad_leading(Integer.to_string(i), 2, "0")}"
  @activate_keys [:prerequisiteIdActivateSpell00, :prerequisiteIdActivateSpell01, :prerequisiteIdActivateSpell02, :prerequisiteIdActivateSpell03]
  @max_quests 3

  @doc "The quests a creature gives (Creature2 `questIdGiven00..24`)."
  @spec given_by(non_neg_integer() | nil) :: [non_neg_integer()]
  def given_by(creature_id), do: quest_ids(creature_id, @giver_keys)

  @doc "The quests a creature receives (Creature2 `questIdReceive00..24`)."
  @spec received_by(non_neg_integer() | nil) :: [non_neg_integer()]
  def received_by(creature_id), do: quest_ids(creature_id, @receiver_keys)

  defp quest_ids(creature_id, keys) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} -> for key <- keys, id = Map.get(creature, key, 0), is_integer(id) and id > 0, do: id
      _ -> []
    end
  end

  defp quest_ids(_, _), do: []

  @spec explain(map()) :: map()
  def explain(%{target: target} = snap) do
    name = target.name || "Creature #{target.creature_id}"

    findings =
      cond do
        target.type == :player -> [info("That is another player. /c why is about quests, creatures, objects, abilities and items.")]
        target.type == :creature or is_integer(target.creature_id) -> quest_ability_findings(target, snap) ++ emote_findings(target, snap) ++ creature_findings(target, snap)
        true -> []
      end

    quest_ids = Enum.flat_map(findings, &Map.get(&1, :quest_ids, []))
    %{name: name, level: target.level, findings: findings, quest_ids: quest_ids}
  end

  defp creature_findings(target, snap) do
    giver = giver_findings(target.creature_id, snap)
    receiver = receiver_findings(target.creature_id, snap)
    anim_state = anim_state_findings(target.creature_id, snap)
    activate = activate_findings(target.creature_id, snap)
    state = state_findings(target, snap)
    giver ++ receiver ++ anim_state ++ activate ++ state
  end

  # Creature2 `prerequisiteIdAnimState` failing for the player: the client builds no activation for
  # the unit at all (see the module doc). Only a decided failure is reported.
  defp anim_state_findings(creature_id, snap) do
    with {:ok, creature} <- Store.get_creature_full(creature_id),
         id when is_integer(id) and id > 0 <- Map.get(creature, :prerequisiteIdAnimState, 0),
         [_ | _] = reasons <- Prereq.explain(id, snap.unit),
         true <- Enum.all?(reasons, &(&1.kind == :known)) do
      why = Enum.map_join(reasons, "; ", & &1.text)

      [
        %{
          kind: :blocked,
          text: "The game offers you no use of it (no click and no talk), only targeting: #{why}."
        }
      ]
    else
      _ -> []
    end
  end

  # -- quests ------------------------------------------------------------------------------

  defp giver_findings(creature_id, snap) do
    quests =
      for id <- given_by(creature_id),
          not done_or_active?(snap.log, id),
          {:ok, reasons} <- [Quest.blockers(id, snap)],
          not Quest.identity_only?(reasons) do
        {id, reasons}
      end

    {blocked, open} = Enum.split_with(quests, fn {_id, reasons} -> Quest.blocked?(reasons) end)

    blocked_findings =
      for {id, reasons} <- Enum.take(blocked, @max_quests) do
        kind = if Enum.any?(reasons, &(&1.kind == :unknown)), do: :unknown, else: :blocked
        %{kind: kind, quest_ids: [id], text: "#{Quest.quote_title(id)}: " <> Enum.map_join(reasons, "; ", & &1.text)}
      end

    open_findings =
      for {id, _} <- Enum.take(open, 2),
          do: %{kind: :info, quest_ids: [id], text: "#{Quest.quote_title(id)} is open to you: talk to it to take it."}

    more = max(length(blocked) - @max_quests, 0)
    blocked_findings ++ open_findings ++ if(more > 0, do: [info("and #{more} more quest#{if more == 1, do: "", else: "s"} you cannot take yet")], else: [])
  end

  defp done_or_active?(log, id) do
    case QuestLog.quest_state(log, id) do
      nil -> false
      _ -> true
    end
  end

  defp receiver_findings(creature_id, snap) do
    ids = received_by(creature_id)

    for id <- ids,
        quest = Map.get(snap.log.quests, id),
        quest.state == 1,
        {:ok, info} <- [Info.get(id)],
        todo = Quest.unfinished(quest, info),
        todo != [] do
      %{kind: :blocked, quest_ids: [id], text: "#{Quest.quote_title(id)} cannot be handed in yet. Still to do: " <> Enum.join(Enum.take(todo, 3), "; ")}
    end
    |> Enum.take(@max_quests)
  end

  # -- using it ----------------------------------------------------------------------------

  defp activate_findings(creature_id, snap) do
    with {:ok, creature} <- Store.get_creature_full(creature_id) do
      ids = for key <- @activate_keys, id = Map.get(creature, key, 0), is_integer(id) and id > 0, do: id
      reasons = Enum.map(ids, &Prereq.explain(&1, snap.unit))

      # The unit can be used when any of its activation prerequisites holds; blocked only when none does.
      if ids != [] and Enum.all?(reasons, &(&1 != [])) do
        for r <- reasons |> hd() do
          %{kind: if(r.kind == :unknown, do: :unknown, else: :blocked), text: "To use it, #{r.text}"}
        end
      else
        []
      end
    else
      _ -> []
    end
  end

  # -- attacking, and loot -----------------------------------------------------------------

  defp state_findings(%{dead?: true, loot: loot} = target, _snap) do
    case loot do
      :mine ->
        [info("It dropped loot for you: click the items on the ground to take them.")]

      :others ->
        [%{kind: :blocked, text: "#{target.name || "It"} dropped loot, but it was tagged by someone else first, so it is theirs (or their group's)."}]

      _ ->
        [%{kind: :blocked, text: "Nothing dropped for you. It may have had nothing to drop, or someone else tagged it first."}]
    end
  end

  defp state_findings(%{dead?: false, type: :creature} = target, snap) do
    mine = Map.get(snap.character, :faction_id)
    reputation = BezgelorWorld.Progress.ReputationCache.get(Map.get(snap.character, :id))
    view = is_integer(target.faction) and target.faction > 0 and is_integer(mine) and Faction.client_disposition(mine, target.faction, reputation)

    cond do
      target.ai_state == :evade ->
        [%{kind: :blocked, text: "It is running back to where it started (evading), so it cannot be hurt until it arrives."}]

      view == :friendly ->
        [%{kind: :blocked, text: "It is friendly to your faction, so you cannot attack it."}]

      view == :neutral and Faction.service_npc?(%{creature_id: target.creature_id}) ->
        [%{kind: :blocked, text: "It is neutral and offers quests or wares, so it cannot be attacked."}]

      view == :neutral and target.faction == 219 and
          Faction.at_peace?(mine, reputation, %{faction: target.faction, creature_id: target.creature_id}) ->
        [
          %{
            kind: :blocked,
            text: "It is Friendly To All and no quest, challenge or event asks you to kill it, so you cannot attack it."
          }
        ]

      view == :neutral and Faction.at_peace?(mine, reputation, %{faction: target.faction, creature_id: target.creature_id}) ->
        [
          %{
            kind: :blocked,
            text:
              "Its people (#{BezgelorWorld.Progress.Reputation.name(target.faction)}) are at peace with you, so you cannot attack it. " <>
                "If your reputation with them falls to hostile, you can."
          }
        ]

      true ->
        []
    end
  end

  defp state_findings(_target, _snap), do: []

  # -- a quest ability's unit --------------------------------------------------------------

  # A living creature that an unfinished objective's zone ability (Quest.ZoneAbilities, on the
  # tracker while the objective is open: Quest.Abilities.wanted/1) would use when cast at it.
  defp quest_ability_findings(%{dead?: false, creature_id: creature_id} = target, snap)
       when is_integer(creature_id) and creature_id > 0 do
    open =
      for {_spell4_id, objective_id} <- MapSet.union(Abilities.wanted(snap.log), Abilities.on_the_forms_bar(snap.log)),
          into: MapSet.new(),
          do: objective_id

    groups = Relations.target_groups(creature_id)

    for quest <- QuestLog.active(snap.log),
        {:ok, info} <- [Info.get(quest.id)],
        o <- info.objectives,
        MapSet.member?(open, o.id),
        spell4_id = ZoneAbilities.spell_for(o.id),
        is_integer(spell4_id),
        creature_id in (ZoneAbilities.targets(spell4_id) || []) or
          ObjectiveRules.matches?(o, {:activate, creature_id}, groups) do
      step = with text when is_binary(text) <- Context.objective_text(o.id), do: BezgelorWorld.Why.Hidden.plain(text)

      ability =
        "Your quest ability for #{Quest.quote_title(quest.id)}#{if step, do: " (\"#{step}\")", else: ""}"

      if friendly_done?(spell4_id, target, snap) do
        # (Rowsdower Roundup: one it rounds up turns friendly, so a friendly one is done: `ZoneAbilities.friendly_spent?/1`)
        %{
          kind: :blocked,
          quest_ids: [quest.id],
          text:
            "#{ability} does not work on it: it is already friendly to you, which is what the ability does."
        }
      else
        %{
          kind: :info,
          quest_ids: [quest.id],
          text:
            "#{ability} works on it: " <>
              cond do
                # (Sylvan Test of Spirit's vind, the one such form)
                Abilities.on_the_forms_bar?(spell4_id) ->
                  "as a vind, stand within #{format_m(ZoneAbilities.radius(spell4_id))} m of it and press Dig on your action bar. " <>
                    "Without the vind form, ask Consort Yaenna for it."

                ZoneAbilities.anywhere?(spell4_id) ->
                  "stand within #{format_m(ZoneAbilities.radius(spell4_id))} m of it and press its button on the quest tracker."

                true ->
                  "with it targeted, within #{format_m(ZoneAbilities.radius(spell4_id))} m, press the button beside that step on the quest tracker."
              end
        }
      end
    end
    |> Enum.take(@max_quests)
  end

  defp quest_ability_findings(_target, _snap), do: []

  defp friendly_done?(spell4_id, target, snap) do
    ZoneAbilities.friendly_spent?(spell4_id) and
      Faction.at_peace?(
        Map.get(snap.character, :faction_id) || 0,
        BezgelorWorld.Progress.ReputationCache.get(Map.get(snap.character, :id)),
        %{faction: target.faction, creature_id: target.creature_id}
      )
  end

  # -- an emote's unit ---------------------------------------------------------------------

  # A living creature that an emote objective the player can advance now counts (`QuestLog.objective_active?/3`:
  # accepted, unfinished, not behind an earlier step; `ObjectiveRules.emote_matches?/4`): the step is done by
  # typing the emote's command at it. Whether this unit already counted is not in the snapshot, so the text
  # says each unit counts once.
  defp emote_findings(%{dead?: false, creature_id: creature_id}, snap)
       when is_integer(creature_id) and creature_id > 0 do
    groups = Relations.target_groups(creature_id)

    for quest <- QuestLog.active(snap.log),
        {:ok, info} <- [Info.get(quest.id)],
        {o, i} <- Enum.with_index(info.objectives),
        QuestLog.objective_active?(snap.log, quest.id, i),
        command = ObjectiveRules.emote_command(o),
        is_binary(command),
        Enum.any?(ObjectiveRules.emote_ids(o), &ObjectiveRules.emote_matches?(o, creature_id, &1, groups)) do
      step = with text when is_binary(text) <- Context.objective_text(o.id), do: BezgelorWorld.Why.Hidden.plain(text)

      %{
        kind: :info,
        quest_ids: [quest.id],
        text: "#{Quest.quote_title(quest.id)}#{if step, do: " (\"#{step}\")", else: ""}: type /#{command} while you target it. Each one counts once."
      }
    end
    |> Enum.uniq()
    |> Enum.take(@max_quests)
  end

  defp emote_findings(_target, _snap), do: []

  defp format_m(radius) when is_float(radius), do: :erlang.float_to_binary(radius, decimals: 0)
  defp format_m(radius), do: to_string(radius)

  defp info(text), do: %{kind: :info, text: text}
end
