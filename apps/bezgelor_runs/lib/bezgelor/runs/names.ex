defmodule Bezgelor.Runs.Names do
  @moduledoc """
  The names of places, bosses, creatures, items, and abilities for the feed, from the game's tables and the
  instance documents. Each is at most 80 characters without control characters, as the protocol
  wants, and something is always said: a creature without a name is called by its number.
  """

  alias BezgelorData.{Instances, Store}

  @doc "The place: the instance, or the world boss itself."
  @spec place(map()) :: String.t()
  def place(%{kind: :bosses, boss: boss}), do: creature(boss)

  def place(%{world_id: world_id}) do
    case Instances.for_world(world_id) do
      %{"name" => name} -> clean(name) || "World #{world_id}"
      _ -> "World #{world_id}"
    end
  end

  @doc "The bosses' Creature2 ids to their encounter: `%{creature_id => %{id, name}}`."
  @spec encounters(map()) :: %{integer() => %{id: String.t(), name: String.t()}}
  def encounters(%{kind: :instance, world_id: world_id}) do
    doc = Instances.for_world(world_id)

    names =
      for %{"id" => id, "name" => name} <- (doc || %{})["encounters"] || [],
          into: %{},
          do: {id, clean(name) || id}

    for {creature_id, id} <- Instances.encounter_creatures(doc),
        into: %{},
        do: {creature_id, %{id: id, name: Map.get(names, id, id)}}
  end

  def encounters(_about), do: %{}

  @doc "A creature's name."
  @spec creature(integer() | nil) :: String.t()
  def creature(id) do
    with {:ok, row} <- BezgelorData.get_creature(id),
         name when name != nil <-
           text(Map.get(row, :localizedTextIdName) || Map.get(row, :name_text_id)) do
      name
    else
      _ -> boss_name(id) || "Creature #{id}"
    end
  end

  # (a clone without the client's tables still knows the documents' bosses)
  defp boss_name(id) do
    Enum.find_value(Instances.all(), fn doc ->
      with slug when is_binary(slug) <- Instances.encounter_creatures(doc)[id],
           %{"name" => name} <- Enum.find(doc["encounters"] || [], &(&1["id"] == slug)),
           do: clean(name),
           else: (_ -> nil)
    end)
  end

  @doc "An item display name when the table is available. Clients can always show its ID."
  @spec item(pos_integer()) :: String.t() | nil
  def item(id) do
    case BezgelorData.get_item(id) do
      {:ok, %{name_text_id: text_id}} -> text(text_id)
      _ -> nil
    end
  end

  @doc "An ability's name, by its Spell4 id."
  @spec ability(integer()) :: String.t()
  def ability(id) do
    with {:ok, %{base_spell_id: base}} <- Store.get(:spells, id),
         {:ok, row} <- Store.get_spell4_base(base),
         name when name != nil <- text(Map.get(row, :localizedTextIdName)) do
      name
    else
      _ -> "Ability #{id}"
    end
  end

  defp text(id) when is_integer(id) and id > 0 do
    case BezgelorData.get_text(id) do
      {:ok, text} -> clean(text)
      _ -> nil
    end
  end

  defp text(_id), do: nil

  # A document's name may have a remark in brackets behind it ("(optional)").
  defp clean(text) when is_binary(text) do
    text =
      text
      |> String.replace(~r/ \([^()]*\)$/u, "")
      |> String.replace(~r/[\x00-\x1f\x7f]+/u, " ")
      |> String.trim()
      |> String.slice(0, 80)

    if text == "", do: nil, else: text
  end

  defp clean(_), do: nil
end
