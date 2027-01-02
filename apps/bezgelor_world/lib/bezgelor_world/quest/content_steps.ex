defmodule BezgelorWorld.Quest.ContentSteps do
  @moduledoc """
  The quest steps that ask for a kind of group content instead of one named place: "Complete Expeditions anywhere
  across Nexus", "Use the Content Finder to complete a Prime Expedition", "Complete a Veteran Adventure".

  The client's rows give the server nothing to use: an ActivateEntity objective with no TargetGroup and no marker,
  whose `data` is 0 or a small number (3 in the expedition rows and 2 in the dungeon rows, but 5 in both a veteran
  adventure's and a Prime dungeon's). What completes each step is in its text alone, so the steps are listed here by
  what their text asks for. A step is done by the success of the content's own public event, for every member the
  event pays (`Zone.PublicEvents`). Prime and veteran are the same instance difficulty (`Matching.Data.difficulty/1`).

  The content's own event is told by PublicEvent's type: 19 an expedition, 1 a dungeon (the raids' events are of type 1
  too, so the instance must be a dungeon), 7, 8, 12, 13, 14, 15 and 18 one adventure each. The two holiday
  expeditions' events are of type 0 and are named: the client's matching table lists their worlds (3044, 3094) with
  the expeditions. They have no Prime form there (match types 11 and 15 do not list them), so they do the steps for any
  expedition and never a Prime one, whatever difficulty the instance has. Rage Logic runs two expedition events one after the other; only the second, 214, ends it.

  A step that asks for one named adventure ("Complete the Bay of Betrayal adventure on Veteran difficulty", 10012;
  "Complete the Hycrest Insurrection adventure in Sim Core H-01", 9151) is not listed: `veteran_adventure_steps/0` and
  `sim_core_steps/0` read it from the client's tables.

  Designed (docs/design/designed-values.md, Quests). Not here: PvP matches (21217, 21369 and the contracts), World
  Stories and housing expeditions, which have no public event of the server's that says they were completed.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Instances.Rules, as: InstanceRules
  alias BezgelorWorld.Matching.Data, as: Finder

  @typedoc "The content a public event completes: its kind, difficulty, world and the medal earned (0 none, 1 bronze)."
  @type finish :: %{
          kind: :expedition | :holiday_expedition | :dungeon | :adventure,
          veteran?: boolean(),
          world_id: non_neg_integer(),
          medal: non_neg_integer()
        }

  @expedition_type 19
  @dungeon_type 1
  @adventure_types [7, 8, 12, 13, 14, 15, 18]

  # "Shade's Eve" (Holiday Expedition: Quiet Downs) and "Protostar Winterfest!" (SuperMall-in-the-Sky).
  @holiday_expeditions [597, 679]
  # "Expedition: Rage Logic" 213, the Positron: 214, the asteroid, follows it.
  @first_halves [213]

  # Lend a Hand 10504 and 10537, Architectural Data 10632 and 10633.
  @expeditions [21_216, 21_368, 21_521, 21_522]
  # Experience Expeditions 10493 and 10494, Architectural Data 10642 and 10643, Troubleshooter 9894.
  @prime_expeditions [21_220, 21_219, 21_535, 21_536, 18_890]
  # Dungeon Master 10506 and 10539.
  @dungeons [21_218, 21_370]
  # Attuning the Key 10500 and 10501: "complete Stormtalon's Lair, Ruins of Kel Voreth, Skullcano, or Sanctuary of the
  # Swordmaiden on Prime Difficulty".
  @key_dungeons [21_228, 21_227]
  @key_dungeon_worlds [382, 1336, 1263, 1271]
  # Dungeon Delver 9929: "a Prime Dungeon with at least a Bronze Medal".
  @medal_dungeons [18_948]
  # A Thirst for Adventure 10495 and 10497, Going On an Adventure! 9910.
  @veteran_adventures [21_202, 21_203, 18_923]

  @doc """
  The QuestObjective ids that the success of public event `event_id` does, in world `world_id`, for a member who
  earned `medal`. `instance` is the zone's instance (`:kind`, `:difficulty`), nil outside one.
  """
  @spec completed_by(non_neg_integer(), map() | nil, non_neg_integer(), non_neg_integer()) :: [
          non_neg_integer()
        ]
  def completed_by(event_id, instance, world_id, medal) do
    case content_kind(event_id, instance) do
      nil ->
        []

      kind ->
        veteran? =
          InstanceRules.difficulty_name(Map.get(instance || %{}, :difficulty)) == :veteran

        steps(%{kind: kind, veteran?: veteran?, world_id: world_id, medal: medal}) ++
          Map.get(sim_core_steps(), event_id, []) ++
          if(veteran?, do: Map.get(veteran_adventure_steps(), event_id, []), else: [])
    end
  end

  @doc "Is QuestObjective `objective_id` one that the end of some content does?"
  @spec step?(non_neg_integer()) :: boolean()
  def step?(objective_id) do
    objective_id in (@expeditions ++
                       @prime_expeditions ++
                       @dungeons ++ @key_dungeons ++ @medal_dungeons ++ @veteran_adventures) or
      Enum.any?(veteran_adventure_steps(), fn {_event, steps} -> objective_id in steps end) or
      Enum.any?(sim_core_steps(), fn {_event, steps} -> objective_id in steps end)
  end

  @activate_entity 5
  @objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]
  @indicator_keys [
    :worldLocationsIdIndicator00,
    :worldLocationsIdIndicator01,
    :worldLocationsIdIndicator02,
    :worldLocationsIdIndicator03
  ]
  # Quest2 questContentFinderTypeEnum of the dungeon and adventure quests; matchTypeEnum of the adventures.
  @group_content 2
  @adventure_match 2

  @doc """
  The steps that ask for one adventure by name on veteran difficulty, by the public event that ends it:
  `%{event id => [objective id]}`.

  A step of a dungeon-and-adventure quest (Quest2 questContentFinderTypeEnum 2) whose row names nothing (ActivateEntity
  with no `data`, TargetGroup, marker or direction) and whose text says "Complete the ... adventure on Veteran
  difficulty" with the name the group finder has for an adventure's world: the ten daily "Adventure: Veteran ..."
  quests (9865-9872, 10011, 10012), Crimelords of Whitevale's two (9869, 9870) also while the finder does not open it:
  their rows name no place that could do the step instead. The Sim Core quests are `sim_core_steps/0`.
  """
  @spec veteran_adventure_steps() :: %{non_neg_integer() => [non_neg_integer()]}
  def veteran_adventure_steps do
    cached(:veteran_adventure_steps, fn quests ->
      named_adventure_steps(
        quests,
        ~r/^Complete the .+ adventure on Veteran difficulty/,
        &names_nothing?/1,
        &Finder.runs?/1
      )
    end)
  end

  @doc """
  The steps that ask for one adventure by name in its Sim Core, by the public event that ends it, on either difficulty:
  `%{event id => [objective id]}`.

  "Complete the Hycrest Insurrection adventure in Sim Core H-01" (9151), War of the Wilds (9745), Siege of Tempest Refuge
  (9746), The Malgrave Trail (9749) and Bay of Betrayal (9957). Their rows are as those of
  `veteran_adventure_steps/0`, with a direction to the Sim Core (9745 a marker too): that is the way to the adventure, not
  what does the step (`ObjectiveRules.location_objective?/1`). "Riot in the Void" (9150) has no instance here,
  and Crimelords of Whitevale (9748) is not in the group finder (`Matching.Data.available?/1`): while that is so, their
  steps are places.
  """
  @spec sim_core_steps() :: %{non_neg_integer() => [non_neg_integer()]}
  def sim_core_steps,
    do: cached(:sim_core_steps, fn quests -> sim_core_steps(quests, &Finder.available?/1) end)

  @doc """
  `sim_core_steps/0` of `quests` where `open?` says which of the group finder's maps can be entered. An adventure that
  cannot be is not won either: its step is not here, and so it is a place.
  """
  @spec sim_core_steps([map()], (map() -> boolean())) :: %{
          non_neg_integer() => [non_neg_integer()]
        }
  def sim_core_steps(quests, open?) do
    named_adventure_steps(
      quests,
      ~r/^Complete the .+ adventure in(side)? Sim Core /,
      &names_no_unit?/1,
      open?
    )
  end

  defp cached(key, build) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      nil ->
        quests = Store.list(:quests)
        table = build.(quests)
        # Static data not loaded yet (a test without the Store): don't cache.
        if quests != [], do: :persistent_term.put({__MODULE__, key}, table)
        table

      table ->
        table
    end
  end

  defp named_adventure_steps(quests, pattern, row?, open?) do
    adventures = finder_adventures(open?)

    for quest <- quests,
        Map.get(quest, :questContentFinderTypeEnum) == @group_content,
        key <- @objective_keys,
        (id = Map.get(quest, key) || 0) != 0,
        {:ok, row} <- [Store.get_quest_objective(id)],
        row?.(row),
        text = plain_text(Map.get(row, :localizedTextIdFull)),
        text =~ pattern,
        {name, events} <- adventures,
        String.contains?(text, name),
        event <- events,
        reduce: %{} do
      acc -> Map.update(acc, event, [id], &[id | &1])
    end
  end

  # The adventures of the group finder that are `open?`: `{name, the ids of the public events that end it}`. "Veteran: The Siege of
  # Tempest Refuge" and "The Siege of Tempest Refuge" are "Siege of Tempest Refuge", whose events are 173 (Exile) and 174.
  defp finder_adventures(open?) do
    ends =
      :public_events
      |> Store.list()
      |> Enum.filter(&(Map.get(&1, :publicEventTypeEnum) in @adventure_types))
      |> Enum.group_by(& &1.worldId, &(Map.get(&1, :ID) || Map.get(&1, :id)))

    for map <- Finder.maps_for_match_type(@adventure_match), open?.(map), uniq: true do
      {map.name |> String.replace_prefix("Veteran: ", "") |> String.replace_prefix("The ", ""),
       Map.get(ends, map.world_id, [])}
    end
  end

  defp names_no_unit?(row) do
    Map.get(row, :type) == @activate_entity and (Map.get(row, :data) || 0) == 0 and
      (Map.get(row, :targetGroupIdRewardPane) || 0) == 0
  end

  defp names_nothing?(row) do
    names_no_unit?(row) and (Map.get(row, :questDirectionId) || 0) == 0 and
      Enum.all?(@indicator_keys, &((Map.get(row, &1) || 0) == 0))
  end

  defp plain_text(text_id),
    do: Regex.replace(~r/<[^>]*>/, BezgelorData.Names.text(text_id) || "", "")

  @doc "The kind of content whose end public event `event_id` is, or nil (a side event, a raid, the open world)."
  @spec content_kind(non_neg_integer(), map() | nil) ::
          :expedition | :holiday_expedition | :dungeon | :adventure | nil
  def content_kind(event_id, _instance) when event_id in @first_halves, do: nil

  def content_kind(event_id, _instance) when event_id in @holiday_expeditions,
    do: :holiday_expedition

  def content_kind(event_id, instance) do
    case Store.get(:public_events, event_id) do
      {:ok, %{publicEventTypeEnum: @expedition_type}} ->
        :expedition

      {:ok, %{publicEventTypeEnum: type}} when type in @adventure_types ->
        :adventure

      {:ok, %{publicEventTypeEnum: @dungeon_type}} ->
        if Map.get(instance || %{}, :kind) == :dungeon, do: :dungeon

      _ ->
        nil
    end
  end

  @doc "The QuestObjective ids that finishing this content does."
  @spec steps(finish()) :: [non_neg_integer()]
  def steps(%{kind: :expedition, veteran?: veteran?}),
    do: @expeditions ++ if(veteran?, do: @prime_expeditions, else: [])

  def steps(%{kind: :holiday_expedition}), do: @expeditions

  def steps(%{kind: :dungeon, veteran?: false}), do: @dungeons

  def steps(%{kind: :dungeon, world_id: world_id, medal: medal}) do
    @dungeons ++
      if(world_id in @key_dungeon_worlds, do: @key_dungeons, else: []) ++
      if(medal >= 1, do: @medal_dungeons, else: [])
  end

  def steps(%{kind: :adventure, veteran?: veteran?}),
    do: if(veteran?, do: @veteran_adventures, else: [])
end
