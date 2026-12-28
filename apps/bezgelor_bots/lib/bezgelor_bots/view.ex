defmodule BezgelorBots.View do
  @moduledoc """
  What one bot's client knows: itself, the units in view, its quests, bags and abilities. `apply/3` takes a message
  the server sent (`BezgelorProtocol.ServerMessages`) and gives the new view and the percepts it makes
  (docs/design/bot-link.md lists them). Nothing here asks the server: a bot knows what a player's client is told.

  A unit's name, level and whether it can be fought come from the client's own tables, as in the real client.
  """

  import Kernel, except: [apply: 3]

  alias BezgelorBots.Roster
  alias BezgelorDb.BotNames
  alias BezgelorWorld.Faction

  # Stats and properties (the client's enums)
  @health 0
  @level 10
  @max_health 7
  @speed 100

  @type_player 20
  @type_ghost 23

  # How many casts it remembers the caster of; a hit follows its cast within seconds.
  @casts 64

  defstruct character_id: nil,
            name: nil,
            class: nil,
            faction: nil,
            guid: nil,
            world: nil,
            position: {0.0, 0.0, 0.0},
            yaw: 0.0,
            health: 0,
            max_health: 0,
            level: 1,
            xp: 0,
            dead: false,
            speed: 1.0,
            in_combat: false,
            target: nil,
            casting: nil,
            # the latest casts in view, newest first: {cast, caster}
            casts: [],
            # The ghost's unit while dead: what resurrect/1 names
            ghost: nil,
            units: %{},
            quests: %{},
            completed: MapSet.new(),
            items: %{},
            money: %{},
            # action bar slot => Spell4Base
            abilities: %{},
            # Spell4 => monotonic ms its cooldown ends
            cooldowns: %{},
            loot: %{},
            vendor: nil,
            group: nil,
            invite: nil

  @type t :: %__MODULE__{}
  @type percept :: [term()]

  @spec new(map()) :: t()
  def new(character) do
    %__MODULE__{
      character_id: character.id,
      name: character.name,
      class: character.class,
      faction: character.faction_id,
      level: character.level
    }
  end

  @doc "Apply a server message. The percepts are lists, as they go on the link."
  @spec apply(t(), atom(), map()) :: {t(), [percept()]}
  def apply(view, name, message)

  # -- the world and the bot itself -------------------------------------------------------------------

  def apply(view, :server_change_world, m) do
    # The body tells of the new world once the bot is in it.
    {%{
       view
       | world: m.world_id,
         position: m.position,
         yaw: m.yaw,
         units: %{},
         loot: %{},
         vendor: nil,
         casting: nil
     }, []}
  end

  def apply(view, :server_player_changed, m), do: {%{view | guid: m.guid}, []}

  def apply(view, :server_player_create, m) do
    {%{view | items: Map.new(m.items, &{&1.guid, &1}), money: m.money, xp: m.xp}, []}
  end

  def apply(view, :server_entity_create, %{guid: guid} = m) when guid == view.guid do
    view = own_stats(view, m.stats, m.properties)
    {%{view | position: m.position || view.position, yaw: m.yaw || view.yaw}, []}
  end

  # After a change of world the bot's own unit has another id, and its create comes before
  # ServerPlayerChanged says so: known by the character.
  def apply(
        %{character_id: me} = view,
        :server_entity_create,
        %{type: @type_player, model: %{character_id: me}} = m
      )
      when me != nil,
      do: __MODULE__.apply(%{view | guid: m.guid}, :server_entity_create, m)

  def apply(view, :server_entity_create, m) do
    unit = unit(view, m)
    view = put_in(view.units[m.guid], unit)

    view =
      if unit.kind == "ghost" and m.model[:character_id] == view.character_id,
        do: %{view | ghost: m.guid},
        else: view

    {view, [["enter", m.guid, shown(unit)]]}
  end

  def apply(view, :server_entity_destroy, %{guid: guid}) do
    if Map.has_key?(view.units, guid) do
      view = %{view | units: Map.delete(view.units, guid), loot: Map.delete(view.loot, guid)}
      view = if view.target == guid, do: %{view | target: nil}, else: view
      {view, [["leave", guid]]}
    else
      {view, []}
    end
  end

  def apply(view, :server_entity_command, %{position: nil}), do: {view, []}

  def apply(view, :server_entity_command, %{guid: guid} = m) when guid == view.guid do
    {%{view | position: m.position, yaw: m.yaw || view.yaw}, [["pos", guid, point(m.position)]]}
  end

  def apply(view, :server_entity_command, m) do
    update_unit(view, m.guid, fn unit ->
      {%{unit | was: unit.position, position: m.position}, [["pos", m.guid, point(m.position)]]}
    end)
  end

  def apply(view, name, m)
      when name in [:server_entity_health_update, :server_player_health_update],
      do: health(view, m.unit_id, m.health)

  def apply(view, name, m)
      when name in [:server_entity_stat_update_integer, :server_entity_stat_update_float] do
    case m.stat do
      @health -> health(view, m.unit_id, trunc(m.value))
      @level -> level(view, m.unit_id, trunc(m.value))
      _ -> {view, []}
    end
  end

  def apply(view, :server_entity_properties_update, %{unit_id: guid} = m) when guid == view.guid,
    do: {own_stats(view, %{}, m.properties), []}

  def apply(view, :server_entity_properties_update, m) do
    update_unit(view, m.unit_id, fn unit ->
      {%{unit | max_health: trunc(m.properties[@max_health] || unit.max_health)}, []}
    end)
  end

  def apply(view, :server_entity_death_state, %{unit_id: guid} = m) when guid == view.guid do
    {%{view | dead: m.dead, casting: nil}, [["dead", guid, m.dead]]}
  end

  def apply(view, :server_entity_death_state, m),
    do:
      update_unit(view, m.unit_id, fn unit ->
        {%{unit | dead: m.dead}, [["dead", m.unit_id, m.dead]]}
      end)

  def apply(view, :server_unit_entered_combat, %{unit_id: guid} = m) when guid == view.guid,
    do: {%{view | in_combat: m.in_combat}, [["combat", guid, m.in_combat]]}

  def apply(view, :server_unit_entered_combat, m),
    do:
      update_unit(view, m.unit_id, fn unit ->
        {%{unit | in_combat: m.in_combat}, [["combat", m.unit_id, m.in_combat]]}
      end)

  def apply(view, :server_entity_target_unit, m),
    do:
      update_unit(view, m.unit_id, fn unit ->
        {%{unit | target: m.target_id}, [["target", m.unit_id, m.target_id]]}
      end)

  def apply(view, :server_resurrection_show, m) do
    {view, [["resurrect", %{cost: m.cost, wait_ms: m.wait_ms, wake_here_ms: m.wake_here_ms}]]}
  end

  # -- combat -----------------------------------------------------------------------------------------------

  def apply(view, :server_spell_start, m) do
    view = if m.caster_id == view.guid and m.pressed, do: %{view | casting: m.cast_id}, else: view
    view = cast_by(view, m.cast_id, m.caster_id)

    telegraphs =
      for t <- m.telegraphs, do: %{id: t.telegraph_id, pos: point(t.position), yaw: number(t.yaw)}

    {view,
     [
       [
         "cast_start",
         m.caster_id,
         %{cast: m.cast_id, spell: m.spell4_id, target: m.target_id, telegraphs: telegraphs}
       ]
     ]}
  end

  # The bot's own press, accepted: its client is told this instead of the start the others see.
  def apply(view, :server_spell_confirm_cast, m),
    do: {%{cast_by(view, m.cast_id, view.guid) | casting: m.cast_id}, []}

  def apply(view, :server_spell_finish, m) do
    {if(view.casting == m.cast_id, do: %{view | casting: nil}, else: view),
     [["cast_end", m.cast_id]]}
  end

  # A hit on every target, then nothing of the cast is left to wait for: the bot may move.
  def apply(view, :server_spell_go, m) do
    view = if view.casting == m.cast_id, do: %{view | casting: nil}, else: view
    {view, hits(view, m)}
  end

  # What lands later, of a cast the client has seen.
  def apply(view, :server_spell_effect_result_announce, m), do: {view, hits(view, m)}

  def apply(view, :server_combat_log, %{kind: kind} = m) when kind in [:damage, :heal] do
    what = if kind == :damage, do: "damage", else: "heal"
    details = %{amount: m.amount, by: m.caster_id, spell: m.spell4_id}

    {view,
     [
       [
         what,
         m.target_id,
         if(kind == :damage, do: Map.put(details, :killed, m.killed), else: details)
       ]
     ]}
  end

  def apply(view, :server_spell_cooldown_start, m) do
    now = System.monotonic_time(:millisecond)
    {put_in(view.cooldowns[m.spell4_id], now + m.ms), [["cooldown", m.spell4_id, m.ms]]}
  end

  # One set per specialisation comes at entry; a bot plays the first.
  def apply(view, :server_action_set, %{spec: spec}) when spec != 0, do: {view, []}

  def apply(view, :server_action_set, m) do
    {%{view | abilities: m.abilities},
     [["abilities", Map.new(m.abilities, fn {slot, id} -> {to_string(slot), id} end)]]}
  end

  # -- quests ------------------------------------------------------------------------------------------------

  def apply(view, :server_quest_init, m) do
    quests =
      Map.new(m.active, &{&1.quest_id, %{state: &1.state, objectives: objectives(&1.objectives)}})

    {%{view | quests: quests, completed: MapSet.new(m.completed)}, []}
  end

  def apply(view, :server_quest_state_change, m) do
    state = quest_state(m.state)
    quest = Map.get(view.quests, m.quest_id, %{objectives: %{}})

    view =
      case m.state do
        3 ->
          %{
            view
            | quests: Map.delete(view.quests, m.quest_id),
              completed: MapSet.put(view.completed, m.quest_id)
          }

        s when s in [1, 2] ->
          put_in(view.quests[m.quest_id], Map.put(quest, :state, s))

        _ ->
          %{view | quests: Map.delete(view.quests, m.quest_id)}
      end

    {view, [["quest", m.quest_id, state]]}
  end

  def apply(view, :server_quest_objective_update, m) do
    quest = Map.get(view.quests, m.quest_id, %{state: 1, objectives: %{}})
    view = put_in(view.quests[m.quest_id], put_in(quest.objectives[m.index], m.progress))
    {view, [["objective", m.quest_id, m.index, m.progress]]}
  end

  # -- things ------------------------------------------------------------------------------------------------

  def apply(view, :server_loot_notify, m) do
    items =
      for i <- m.items,
          do: %{
            unit: i.unit_id,
            type: i.type,
            item: i.item_id,
            count: i.amount,
            roll: i.requires_roll
          }

    {put_in(view.loot[m.owner_id], m.items), [["loot", m.owner_id, items]]}
  end

  def apply(view, :server_loot_grant, m),
    do:
      {view,
       [["looted", m.looter_id, %{type: m.item.type, item: m.item.item_id, count: m.item.amount}]]}

  def apply(view, :server_item_add, %{item: item}),
    do: {put_in(view.items[item.guid], item), [["item", item_shown(item)]]}

  def apply(view, :server_item_delete, m),
    do: {%{view | items: Map.delete(view.items, m.guid)}, []}

  def apply(view, name, m) when name in [:server_item_move, :server_item_swap] do
    items =
      Enum.reduce(m.moves, view.items, fn move, items ->
        change_item(items, move.guid, &%{&1 | location: move.location, index: move.index})
      end)

    {%{view | items: items}, []}
  end

  def apply(view, :server_item_stack_count_update, m),
    do: {%{view | items: change_item(view.items, m.guid, &%{&1 | count: m.count})}, []}

  def apply(view, :server_vendor_items_updated, m) do
    items = for i <- m.items, do: %{index: i.index, item: i.item_id}
    {%{view | vendor: m.guid}, [["vendor", m.guid, items]]}
  end

  def apply(view, :server_experience_gained, m),
    do: {%{view | xp: view.xp + m.total}, [["xp", m.total]]}

  def apply(view, :server_generic_error, m), do: {view, [["refused", m.error]]}
  def apply(view, :server_dialog_start, m), do: {view, [["dialog", m.unit_id]]}

  # -- people ------------------------------------------------------------------------------------------------

  def apply(view, :server_chat, %{self: true}), do: {view, []}

  def apply(view, :server_chat, m) do
    case channel(m.channel) do
      nil -> {view, []}
      name -> {view, [["chat", name, %{from: m.from, unit: m.unit_id, text: m.text}]]}
    end
  end

  def apply(view, :server_group_invite_received, m),
    do: {%{view | invite: m.group_id}, [["invited", m.from]]}

  def apply(view, :server_group_join, m) do
    members = Map.new(m.members, &{&1.character_id, &1})

    group_changed(%{
      view
      | group: %{id: m.group_id, leader: m.leader_id, members: members},
        invite: nil
    })
  end

  def apply(%{group: %{}} = view, :server_group_member_add, m),
    do:
      view
      |> put_in([Access.key!(:group), :members, m.member.character_id], m.member)
      |> group_changed()

  def apply(%{group: %{}} = view, :server_group_remove, m)
      when m.character_id != view.character_id,
      do:
        view
        |> update_in([Access.key!(:group), :members], &Map.delete(&1, m.character_id))
        |> group_changed()

  def apply(view, name, _m) when name in [:server_group_remove, :server_group_leave],
    do: group_changed(%{view | group: nil})

  def apply(view, :server_group_send_ready_check, m),
    do: {view, [["ready_check", m.character_id]]}

  def apply(view, _name, _message), do: {view, []}

  # -- questions ---------------------------------------------------------------------------------------------

  @doc "The people in view (not the bots), with their units."
  @spec people(t()) :: [{integer(), map()}]
  def people(view),
    do: Enum.filter(view.units, fn {_guid, unit} -> unit.kind == "player" and not unit.bot end)

  @doc "Whether a person is in view within `range`, or in the bot's group."
  @spec near_person?(t(), number()) :: boolean()
  def near_person?(view, range) do
    grouped_with_person?(view) or
      Enum.any?(people(view), fn {_, unit} -> distance(unit.position, view.position) <= range end)
  end

  defp grouped_with_person?(%{group: nil}), do: false

  defp grouped_with_person?(view),
    do:
      Enum.any?(view.group.members, fn {id, m} ->
        id != view.character_id and BotNames.bare(m.name) == m.name
      end)

  @doc "Whether this unit is a person of the bot's own group."
  @spec group_mate?(t(), map()) :: boolean()
  def group_mate?(%{group: nil}, _unit), do: false
  def group_mate?(view, unit), do: Map.has_key?(view.group.members, unit.character_id)

  @doc "Where the ability of an action bar slot is in the ability book: what a cast names. Nil for an empty slot."
  @spec book_index(t(), integer()) :: integer() | nil
  def book_index(view, slot) do
    with base when is_integer(base) <- view.abilities[slot],
         {_, item} <-
           Enum.find(view.items, fn {_, i} -> i.location == 4 and i.item_id == base end),
         do: item.index
  end

  @doc "The bot's own state, as `state` answers it: what its client holds."
  @spec state(t()) :: map()
  def state(view) do
    %{
      self: self_state(view),
      quests:
        for(
          {id, q} <- view.quests,
          do: %{
            quest: id,
            state: quest_state(q.state),
            objectives: Map.new(q.objectives, fn {i, n} -> {to_string(i), n} end)
          }
        ),
      completed: Enum.sort(view.completed),
      items:
        for(
          {_, i} <- view.items,
          i.location != 4,
          do: item_shown(i)
        ),
      money: Map.new(view.money, fn {id, amount} -> {to_string(id), amount} end),
      abilities: Map.new(view.abilities, fn {slot, id} -> {to_string(slot), id} end),
      group: group_state(view),
      units: for({guid, unit} <- view.units, do: Map.put(shown(unit), :guid, guid))
    }
  end

  @doc "The short form of the bot itself, as `attached` has it."
  @spec self_state(t()) :: map()
  def self_state(view) do
    %{
      guid: view.guid,
      name: view.name,
      class:
        Roster.describe(%{class: view.class, race: nil, faction_id: nil, active_path: nil}).class,
      level: view.level,
      xp: view.xp,
      world: view.world,
      pos: point(view.position),
      hp: fraction(view.health, view.max_health),
      dead: view.dead
    }
  end

  @spec distance({number(), number(), number()} | nil, {number(), number(), number()} | nil) ::
          float()
  def distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  def distance(_, _), do: 1.0e9

  @doc "A position as the link has it: centimetres are enough."
  @spec point({number(), number(), number()} | nil) :: [float()] | nil
  def point({x, y, z}), do: [number(x), number(y), number(z)]
  def point(nil), do: nil

  # -- parts -------------------------------------------------------------------------------------------------

  defp hits(view, m) do
    by = with {_, caster} <- List.keyfind(view.casts, m.cast_id, 0), do: caster

    for t <- m.targets, hit <- t.hits do
      [
        "damage",
        t.unit_id,
        %{cast: m.cast_id, by: by, amount: hit.damage, shield: hit.shield, killed: hit.killed}
      ]
    end
  end

  defp cast_by(view, cast, caster),
    do: %{view | casts: Enum.take([{cast, caster} | view.casts], @casts)}

  defp number(value), do: Float.round(value / 1, 2)

  defp unit(view, m) do
    creature = m.model[:creature_id]
    name = m.model[:name] || BezgelorWorld.BugReport.Context.creature_name(creature)

    %{
      kind: kind(m.type),
      creature_id: creature,
      character_id: m.model[:character_id],
      name: name,
      bot:
        m.type in [@type_player, @type_ghost] and is_binary(name) and BotNames.bare(name) != name,
      level: trunc(m.stats[@level] || 0),
      position: m.position,
      was: m.position,
      health: trunc(m.stats[@health] || 0),
      max_health: trunc(m.properties[@max_health] || m.stats[@health] || 0),
      disposition: disposition(view.faction, m.faction),
      tag_owner: m.tag_owner,
      target: nil,
      in_combat: false,
      dead: false
    }
  end

  defp kind(0), do: "creature"
  defp kind(5), do: "node"
  defp kind(18), do: "loot"
  defp kind(@type_player), do: "player"
  defp kind(@type_ghost), do: "ghost"
  defp kind(_), do: "object"

  defp disposition(own, other) when is_integer(own) and is_integer(other),
    do: Faction.disposition(own, other)

  defp disposition(_own, _other), do: :neutral

  @doc "What a program is told of a unit. `bot` only where it says something."
  @spec shown(map()) :: map()
  def shown(unit) do
    base = %{
      kind: unit.kind,
      name: unit.name,
      level: unit.level,
      pos: point(unit.position),
      hp: fraction(unit.health, unit.max_health),
      stance: unit.disposition
    }

    base = if unit.creature_id, do: Map.put(base, :id, unit.creature_id), else: base
    if unit.kind in ["player", "ghost"], do: Map.put(base, :bot, unit.bot), else: base
  end

  defp own_stats(view, stats, properties) do
    %{
      view
      | health: trunc(stats[@health] || view.health),
        level: trunc(stats[@level] || view.level),
        max_health: trunc(properties[@max_health] || view.max_health),
        speed: properties[@speed] || view.speed
    }
  end

  defp health(view, guid, health) when guid == view.guid do
    {%{view | health: health}, [["hp", guid, fraction(health, view.max_health)]]}
  end

  defp health(view, guid, health) do
    update_unit(view, guid, fn unit ->
      unit = %{unit | health: health, max_health: max(unit.max_health, health)}
      {unit, [["hp", guid, fraction(health, unit.max_health)]]}
    end)
  end

  defp level(view, guid, level) when guid == view.guid,
    do: {%{view | level: level}, [["level", guid, level]]}

  defp level(view, guid, level),
    do: update_unit(view, guid, &{%{&1 | level: level}, [["level", guid, level]]})

  defp update_unit(view, guid, fun) do
    case view.units do
      %{^guid => unit} ->
        {unit, percepts} = fun.(unit)
        {put_in(view.units[guid], unit), percepts}

      _ ->
        {view, []}
    end
  end

  # An item as a program sees it; `starts_quest` when using it offers a quest (accept it with `accept_quest` and
  # the item's `at`).
  defp item_shown(item) do
    shown = %{item: item.item_id, count: item.count, at: [item.location, item.index]}

    case BezgelorBots.Intents.starts_quest(item) do
      0 -> shown
      quest -> Map.put(shown, :starts_quest, quest)
    end
  end

  defp change_item(items, guid, fun) do
    case items do
      %{^guid => item} -> Map.put(items, guid, fun.(item))
      _ -> items
    end
  end

  defp fraction(_health, max) when max <= 0, do: nil
  defp fraction(health, max), do: Float.round(min(health / max, 1.0), 3)

  defp objectives(list),
    do: list |> Enum.with_index() |> Map.new(fn {progress, index} -> {index, progress} end)

  defp quest_state(1), do: "accepted"
  defp quest_state(2), do: "achieved"
  defp quest_state(3), do: "completed"
  defp quest_state(4), do: "botched"
  defp quest_state(_), do: "gone"

  # What is said to the bot or near it. The channels of the whole world are not a bot's business.
  defp channel(4), do: "say"
  defp channel(5), do: "yell"
  defp channel(6), do: "whisper"
  defp channel(7), do: "party"
  defp channel(34), do: "whisper"
  defp channel(_), do: nil

  defp group_changed(view), do: {view, [["group", group_state(view)]]}

  defp group_state(%{group: nil}), do: nil

  defp group_state(%{group: group}) do
    %{
      leader: group.leader,
      members:
        for(
          {id, m} <- group.members,
          do: %{character: id, name: m.name, level: m.level, leader: id == group.leader}
        )
    }
  end
end
