defmodule BezgelorWorld.Quest.StepForms do
  @moduledoc """
  A quest step done in a form: the spell that shows the bar holding the next step's ability.

  Sylvan Test of Spirit (7023, Celestion): "Speak to Yaenna to be transformed" (the quest text), step 0
  TalkTo Consort Yaenna (QuestObjective 12825, "Ask Yaenna to restore your vind form"), then step 1, cast
  "Vind Tracking Sense" (12879, SpellSuccess on Spell4 36715), then the digs (Spell4 38040 "Q7023 Dig").
  Sense, Dig and Jump Hover (37447) are ActionBarShortcutSet 333, the bar of Spell4 36424 "Q7023 - Spirit
  Vind Disguise" (a Disguise as the Spirit Vind 33217 and an ActionBarSet of 333). Nothing in the client data
  casts 36424: in retail the server's script did, at the talk. Without it the player kept their own look and
  had no Sense or Dig on a bar (reports on GitHub #1075).

  The rule (`rules/0`), read from the tables: a spell with a Disguise effect (0x1F) and an ActionBarSet
  effect (0x17) whose ActionBarShortcutSet holds the spell of a SpellSuccess objective `index` > 0 of a
  quest is that quest's form from step `index` on. The player is put under it when the step before is
  complete while the quest is Accepted, and it is taken off when the quest is no longer Accepted (the last
  dig makes it Achieved; an abandon). Over the client data the rule finds Sylvan Test of Spirit's
  36424 only. (Without the Disguise it would also take 36487 "Q6904 Activate Aromatic Explosive", whose bar
  327 holds the spell of step 1 of quest 6903: no form, and tagged for another quest, so not this rule's.) When the form goes is designed (docs/design/designed-values.md, "Sylvan Test of Spirit (7023) as recorded"):
  retail's "Leave Vind" (38035) is only a RavelSignal to its script.

  The form is for the place where the quest's own step before it is done, and only in the open world
  (#2685): a player who had done the talk and kept the last dig open came to another world still under
  the form, its bar and Dig. `wanted/2` takes the player's world, position and area (`place/0`) and keeps
  a rule whose quest is done there. Where a rule belongs is read from its step before's map markers: the
  world and WorldZone of the WorldLocation2 the step is done at (for 7023, the talk's Yaenna in Sylvan
  Glade, world 51, zone 300), which holds for the zone itself and every zone inside it
  (`WorldZone.ancestors/1`: 1806, a cave of the glade, but not 1828 beside it). A residence or an
  instance map is not the open world, and an area the map does not have there counts only at the step's
  own markers: a stale report of the glade is not the place. A form already on stays on over such ground
  (`wanted/3`): the map has a hole of 32 m in the glade itself, beside the first Dig Spot. On a server
  without the map's file (they are optional) the area is the one the client reports (`area/2`). There a
  teleport inside the world to a place that names its zone (a recall, `/stuck`) leaves the zone process with
  the area from before it, so the form is late until the client reports another one: a known gap. `wanted/1`
  stays the log's alone, for a caller with no place to give.

  A form whose Disguise names a Vehicle of the client's (`Zone.VehicleSeats.vehicle/1`: the Spirit Vind 33217,
  CreationTypeEnum 3 with UnitVehicle 417) is not worn but ridden (`vehicle` in the rule, `Zone.Mounts.form?/1`), as a
  recording of the live servers shows it: its bar takes the class bar's place, so the class's abilities are out of reach,
  and the fourth button of that bar gets the player out. Who gets out has to ask for the form again: the step before
  is undone (`rule_of/1`; the step's text is "Ask Yaenna to restore your vind form", and it is optional), so nothing puts them
  back in on its own. Out of its place the form lasts `leave_ms/0` more, under a warning (`text/2`). Designed.

  The form is put on without the 2 s cast 36424 has (designed): movement interrupts that one, and a
  player who comes back into the glade is on the move.
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Quest.{Abilities, Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.VehicleSeats

  @action_bar_set 0x17
  @disguise 0x1F
  # Texts of the client's no table ties to anything, none in a recording: "Return to Sylvan Glade before you lose your
  # vind spirit form." and "You'll need the spirit of the vind to find the spirit totem. Return to Yaenna."
  @texts %{36_424 => %{leaving: 494_859, lost: 347_862}}
  @leave_ms 10_000
  # ActionBarShortcutSet button types that name a Spell4.
  @spell_buttons [6, 7, 10]
  @accepted 1

  @type rule :: %{
          quest: non_neg_integer(),
          index: pos_integer(),
          spell4_id: non_neg_integer(),
          set: non_neg_integer(),
          vehicle: non_neg_integer() | nil,
          homes: [{non_neg_integer(), non_neg_integer()}],
          trigger: map() | nil
        }

  @typedoc """
  Where a player is, as the zone hands it over: the world this zone is, the position it has for the
  player, the area there (`area/2`; `nil` where the map has none), and
  whether this is the world's own open map rather than a residence or an instance map (`open`).
  """
  @type place :: %{
          world_id: non_neg_integer() | nil,
          position: {number(), number(), number()} | nil,
          area: non_neg_integer() | nil,
          open: boolean()
        }

  @doc "Every form of the rule (see the module doc), built once from the client tables."
  @spec rules() :: [rule()]
  def rules do
    case :persistent_term.get({__MODULE__, :rules}, nil) do
      nil ->
        effects = Store.list(:spell4_effects)
        rules = build(effects)
        # Static data not loaded yet (a test without the Store): don't cache.
        if effects != [], do: :persistent_term.put({__MODULE__, :rules}, rules)
        rules

      rules ->
        rules
    end
  end

  @doc """
  The form spells `log` calls for: those of the rules whose quest is Accepted and whose step before
  the form's is complete, wherever the player is. For a caller with no place to give; a zone puts the
  form on by `wanted/2`.
  """
  @spec wanted(term()) :: MapSet.t(non_neg_integer())
  def wanted(log), do: log |> open_rules() |> MapSet.new(& &1.spell4_id)

  @doc """
  The form spells `log` calls for of a player at `place` (`place/0`): those of the rules whose quest is
  Accepted, whose step before the form's is complete, and whose place the player is in (`here?/2`). A form
  of `held` (those the player has on) also stays in the rule's world where the map knows no area.
  """
  @spec wanted(term(), place(), MapSet.t(non_neg_integer())) :: MapSet.t(non_neg_integer())
  def wanted(log, place, held \\ MapSet.new()) do
    for %{spell4_id: spell} = rule <- open_rules(log),
        here?(rule, place) or (spell in held and unmapped?(rule, place)),
        into: MapSet.new(),
        do: spell
  end

  # The rules whose quest `log` has Accepted with the step before the form's complete, wherever the
  # player is.
  defp open_rules(%QuestLog{} = log) do
    for %{quest: quest, index: index} = rule <- rules(),
        QuestLog.quest_state(log, quest) == @accepted,
        QuestLog.objective_complete?(log, quest, index - 1),
        do: rule
  end

  defp open_rules(_log), do: []

  @doc "The rule whose form is ridden as Creature2 `creature_id`, or nil."
  @spec rule_of(non_neg_integer() | nil) :: rule() | nil
  def rule_of(nil), do: nil
  def rule_of(creature_id), do: Enum.find(rules(), &(&1.vehicle == creature_id))

  @doc "The text the player of form `spell4_id` is shown when they are `:leaving` its place or have `:lost` it, or nil."
  @spec text(non_neg_integer(), :leaving | :lost) :: non_neg_integer() | nil
  def text(spell4_id, which), do: get_in(@texts, [spell4_id, which])

  @doc "How long a form that is ridden lasts out of its place (ms, designed)."
  @spec leave_ms() :: pos_integer()
  def leave_ms, do: @leave_ms

  @doc """
  The area of a `place/0`: the map's (`BezgelorData.ZoneMap.zone_at/2`), or the client's last report where the server
  has no file of the map. nil where the map has none: the report is not asked there, it may be of ground left behind.
  """
  @spec area({:ok, pos_integer()} | :none | :unknown, non_neg_integer() | nil) ::
          pos_integer() | nil
  def area({:ok, area}, _reported), do: area
  def area(:unknown, reported) when is_integer(reported) and reported > 0, do: reported
  def area(_none, _reported), do: nil

  @doc """
  Is `place` in a rule's own place: the open world of the WorldLocation2 its step before is done at, and
  that WorldZone or one inside it (`WorldZone.ancestors/1`)?

  The area is the map's at the player's position; where the map has none, a map marker of the step before
  (its WorldLocation2, a verified place of the step) counts as its place. A place neither knows, a
  residence and an instance map are not it.
  """
  @spec here?(rule(), place()) :: boolean()
  def here?(%{homes: homes} = rule, place) when is_list(homes) do
    with true <- Map.get(place, :open) == true,
         world when is_integer(world) <- Map.get(place, :world_id),
         # (the actual world first: another world is no place of this rule, whatever its area)
         true <- Enum.any?(homes, fn {home_world, _zone} -> home_world == world end) do
      case area_at(rule, place, world) do
        # (the player stands at the step's own verified marker)
        :home -> homes != []
        area when is_integer(area) -> in_home?(homes, area)
        _ -> false
      end
    else
      _ -> false
    end
  end

  def here?(_rule, _place), do: false

  # Ground of the rule's world that the map has no area for.
  defp unmapped?(%{homes: homes}, %{open: true, world_id: world, area: nil}),
    do: Enum.any?(homes, fn {home_world, _zone} -> home_world == world end)

  defp unmapped?(_rule, _place), do: false

  defp in_home?(homes, area) do
    Enum.any?(homes, fn {_world, home_zone} ->
      area == home_zone or home_zone in WorldZone.ancestors(area)
    end)
  end

  # The area the player stands in: the map's, else a map marker of the step before (`:home`). nil when
  # neither can say, and an area neither knows is never a home (a stale report is not the place).
  defp area_at(rule, place, world) do
    case Map.get(place, :area) do
      area when is_integer(area) and area > 0 ->
        area

      _ ->
        if at_trigger?(rule, place, world), do: :home
    end
  end

  # The player is inside a map marker of the step before the form's (its WorldLocation2, in the same
  # world): the place the step is done at.
  defp at_trigger?(%{trigger: %{} = objective}, place, world) do
    case Map.get(place, :position) do
      position when is_tuple(position) -> ObjectiveRules.at_location?(objective, world, position)
      _ -> false
    end
  end

  defp at_trigger?(_rule, _place, _world), do: false

  defp build(effects) do
    disguises =
      for e <- effects,
          Map.get(e, :effectType) == @disguise,
          into: %{},
          do: {e.spellId, Map.get(e, :dataBits02, 0)}

    setters =
      for e <- effects,
          Map.get(e, :effectType) == @action_bar_set,
          is_map_key(disguises, e.spellId),
          set = Map.get(e, :dataBits00, 0) || 0,
          set > 0,
          uniq: true,
          do: {set, e.spellId}

    by_spell =
      for {set, setter} <- setters,
          button <- 0..11,
          {type, spell} <- [Store.action_bar_shortcut(set, button)],
          type in @spell_buttons and spell > 0 and spell != setter,
          reduce: %{} do
        acc -> Map.update(acc, spell, [{set, setter}], &[{set, setter} | &1])
      end

    for quest <- Store.list(:quests),
        quest_id = Map.get(quest, :id) || Map.get(quest, :ID),
        is_integer(quest_id),
        {:ok, info} <- [Info.get(quest_id)],
        {o, index} <- Enum.with_index(info.objectives),
        index > 0,
        o.type in Abilities.spell_success_types(),
        {set, setter} <- Map.get(by_spell, o.data, []),
        uniq: true,
        do: %{
          quest: quest_id,
          index: index,
          spell4_id: setter,
          set: set,
          vehicle: if(VehicleSeats.vehicle(disguises[setter]), do: disguises[setter]),
          # The step before the form's: the place the form belongs to is where it is done.
          trigger: Enum.at(info.objectives, index - 1),
          homes: homes(Enum.at(info.objectives, index - 1))
        }
  end

  # The worlds and WorldZones the WorldLocation2 markers of a step lie in.
  defp homes(objective) when is_map(objective) do
    for location <- Map.get(objective, :locations, []),
        {:ok, row} <- [Store.get_world_location(location)],
        world = Map.get(row, :worldId),
        zone = Map.get(row, :worldZoneId),
        is_integer(world) and world > 0 and is_integer(zone) and zone > 0,
        uniq: true,
        do: {world, zone}
  end

  defp homes(_objective), do: []
end
