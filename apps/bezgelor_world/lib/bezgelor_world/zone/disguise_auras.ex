defmodule BezgelorWorld.Zone.DisguiseAuras do
  @moduledoc """
  A player's Disguise auras (Spell4 effect 31): while one lasts the player looks like the Creature2 it names
  (`:disguise`, the row's dataBits02), as "Q6665 - Veggie Disguise" (Spell4 34861) makes the player the Veggie
  Carrot Sprout 30453, Creature2DisplayGroup 25188, Creature2DisplayInfo 22601.

  The client draws the new model only when the server sends it. Its effect factory (0x140718120) builds no
  effect object of its own for type 31, so the spell alone plays its visual on the player's own model.
  ServerEntityVisualUpdate's handler (0x1403dbb70) stores the CreatureId (the Creature2 at unit `+0x18`, its id
  at `+0x20`) and the DisplayInfo (unit `+0xd08`, 0 clears it) and rebuilds the model (0x1404674c0). The model
  description (0x140466ec0) is built from the Creature2DisplayInfo when the unit has one, scaled by the
  Creature2's, and from the unit's race and sex when it has none. ServerEntityCreate's DisplayInfo goes to the
  same place (0x140456960); a player's create has no CreatureId.

  The handler sets both fields on every visual update, so every update and create of a disguised player carries
  the disguise (`dress/2`, `dress_create/2`), and one without it, sent when the last disguise goes
  (`aura_events/3`), gives the player's own model back. The newest disguise wins.

  While disguised, the player's item visuals are not sent: the client attaches each one to the unit's model
  (0x140466d20), and the creature's display brings its own (Creature2DisplayInfo's item list, applied in
  0x1404674c0). A hoverboard the player rides is added after this by the callers and stays. This is a designed
  value (docs/design/designed-values.md, "Disguise").
  """

  alias BezgelorData.Store
  alias BezgelorWorld.EquipmentRefresh

  @doc "The Creature2 of the player's newest Disguise aura, or nil."
  @spec creature(map() | nil) :: pos_integer() | nil
  def creature(%{auras: auras}) do
    auras
    |> aura_list()
    |> Enum.filter(&disguise?/1)
    |> Enum.max_by(&{Map.get(&1, :applied_at, 0), Map.get(&1, :effect_unique_id, 0)}, fn ->
      nil
    end)
    |> case do
      nil -> nil
      aura -> aura.disguise
    end
  end

  def creature(_info), do: nil

  @doc """
  The look `{creature_id, display_info}` of the player's newest Disguise aura, or nil when it has none or its
  creature has no display. The display is the first entry of the creature's Creature2DisplayGroup
  (`Store.display_info_for_group/1`); the two Veggie disguises' groups have one entry each.
  """
  @spec look(map() | nil) :: {pos_integer(), pos_integer()} | nil
  def look(info) do
    with creature_id when is_integer(creature_id) <- creature(info),
         {:ok, %{display_group_id: group}} <- Store.get(:creatures, creature_id),
         display_info when display_info > 0 <- Store.display_info_for_group(group) do
      {creature_id, display_info}
    else
      _ -> nil
    end
  end

  @doc "A ServerEntityVisualUpdate for the player, with the look of its newest disguise if it has one."
  @spec dress(struct(), map() | nil) :: struct()
  def dress(update, info), do: dress_with(update, look(info))

  @doc "`dress/2` with the look already worked out (`look/1`)."
  @spec dress_with(struct(), {pos_integer(), pos_integer()} | nil) :: struct()
  def dress_with(update, nil), do: update

  def dress_with(update, {creature_id, display_info}),
    do: %{update | creature_id: creature_id, display_info: display_info, item_visuals: []}

  @doc "The player's ServerEntityCreate, with the display of its newest disguise if it has one (a player's create has no CreatureId)."
  @spec dress_create(struct(), map() | nil) :: struct()
  def dress_create(packet, info) do
    case look(info) do
      nil -> packet
      {_creature_id, display_info} -> %{packet | display_info: display_info, visible_items: []}
    end
  end

  @doc "A Disguise aura came or went: the zone sees the player's look again."
  @spec aura_events(map(), non_neg_integer(), list()) :: map()
  def aura_events(state, guid, events) do
    if Enum.any?(events, &disguise_event?/1),
      do: EquipmentRefresh.refresh_visuals(state, guid),
      else: state
  end

  @doc "Does `events` (aura events of `Spell.Auras`) start or end a Disguise?"
  @spec disguise_event?(term()) :: boolean()
  def disguise_event?({:added, aura}), do: disguise?(aura)
  def disguise_event?({:removed, aura, _reason}), do: disguise?(aura)
  def disguise_event?(_event), do: false

  defp disguise?(aura),
    do: is_map(aura) and is_integer(Map.get(aura, :disguise)) and aura.disguise > 0

  defp aura_list(auras) when is_map(auras),
    do: auras |> Map.values() |> List.flatten() |> Enum.filter(&is_map/1)

  defp aura_list(auras) when is_list(auras), do: auras |> List.flatten() |> Enum.filter(&is_map/1)
  defp aura_list(_auras), do: []
end
