defmodule BezgelorWorld.ModuleChecks do
  @moduledoc """
  Where the game asks the enabled server modules whether a player may do something: the checks `may_equip`,
  `may_install_rune` and `may_interact` of `Bezgelor.Hooks`. Every function answers `:ok` or `{:deny, text}`, with the
  text for the player. Without a module that uses the check it costs one table read and the payload is never built.

  A character is a map with `:id` and, where the caller has them, `:name` and `:level`.
  """

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.{MayEquip, MayInstallRune, MayInteract}
  alias BezgelorData.{ScaledItems, Store}

  @type character :: %{required(:id) => integer() | nil, optional(atom()) => term()}
  @type answer :: :ok | {:deny, String.t()}

  @doc "May `character` wear `item` (an item of `BezgelorWorld.Inventory`) in equipment slot `slot`?"
  @spec equip(character(), map(), non_neg_integer()) :: answer()
  def equip(character, item, slot) do
    Hooks.check(:may_equip, fn ->
      struct!(
        %MayEquip{
          character_id: character.id,
          level: character[:level],
          realm_id: BezgelorCore.Realm.id(),
          item_id: item.item_id,
          slot: slot
        },
        facts(item)
      )
    end)
  end

  @doc "What a module is told of `item` (an item of `BezgelorWorld.Inventory`): what it is, its quality and its runes."
  @spec facts(map()) :: map()
  def facts(item) do
    row = item_row(item)

    %{
      item_id: item.item_id,
      quality: row[:quality_id],
      family_id: row[:family_id],
      category_id: row[:category_id],
      type_id: row[:type_id],
      runes: runes(item[:stored])
    }
  end

  # The slots with a rune in them: `%{"slots" => [type], "installed" => [rune item id or 0]}` (`Runecrafting`).
  defp runes(%{runes: %{"installed" => installed}}) when is_list(installed),
    do: Enum.count(installed, &(is_integer(&1) and &1 > 0))

  defp runes(_stored), do: 0

  @doc "May `character` put the runes `rune_item_ids` into the item `item_id`?"
  @spec install_runes(character(), non_neg_integer(), [pos_integer()], boolean()) :: answer()
  def install_runes(character, item_id, rune_item_ids, equipped?) do
    Hooks.check(:may_install_rune, fn ->
      %MayInstallRune{
        character_id: character.id,
        level: character[:level],
        realm_id: BezgelorCore.Realm.id(),
        item_id: item_id,
        rune_item_ids: rune_item_ids,
        equipped?: equipped?
      }
    end)
  end

  @doc "May `character` trade, group, mail and so on, with `other` when there is one?"
  @spec interact(MayInteract.kind(), character(), character() | nil) :: answer()
  def interact(kind, character, other \\ nil) do
    Hooks.check(:may_interact, fn ->
      %MayInteract{
        kind: kind,
        character_id: character.id,
        name: character[:name],
        level: character[:level],
        other_character_id: other[:id],
        other_name: other[:name],
        other_level: other[:level],
        realm_id: BezgelorCore.Realm.id()
      }
    end)
  end

  @doc "`interact/3` with each of `others`: the first refusal, or `:ok`."
  @spec interact_all(MayInteract.kind(), character(), [character()]) :: answer()
  def interact_all(kind, character, others) do
    if Hooks.check?(:may_interact) do
      Enum.find_value(others, :ok, fn other ->
        case interact(kind, character, other) do
          :ok -> nil
          deny -> deny
        end
      end)
    else
      :ok
    end
  end

  @doc "May the members of the group finder `a` and `b` (`%{cid, name, level}`) be in one team?"
  @spec team?(map(), map()) :: boolean()
  def team?(a, b), do: interact(:group_finder, finder(a), finder(b)) == :ok

  @doc "May these members (`%{cid, name, level}`) join the group finder together?"
  @spec queue([map()]) :: answer()
  def queue(members) do
    if Hooks.check?(:may_interact), do: members |> Enum.map(&finder/1) |> queue_each(), else: :ok
  end

  defp queue_each([]), do: :ok

  defp queue_each([member | rest]) do
    with :ok <- interact(:group_finder, member),
         :ok <- interact_all(:group_finder, member, rest),
         do: queue_each(rest)
  end

  defp finder(member), do: %{id: member.cid, name: member[:name], level: member[:level]}

  # The client's row with the quality of the copy, as the runes and the properties of an item have it.
  defp item_row(%{item_id: item_id} = item) do
    case Store.get(:items, item_id) do
      {:ok, row} -> ScaledItems.row(row, ScaledItems.saved(item[:stored]))
      _ -> %{}
    end
  end
end
