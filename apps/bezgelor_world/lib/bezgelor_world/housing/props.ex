defmodule BezgelorWorld.Housing.Props do
  @moduledoc """
  The creatures of usable decor (HousingDecorInfo.`creature2IdActiveProp`) with
  their display info, from `apps/bezgelor_data/priv/data/housing_props.json`
  (`tools/housing/generate_props.py`). Loaded once into `:persistent_term`; a
  missing file means no usable decor spawns anything.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Faction

  require Logger

  @file_name "housing_props.json"

  @doc "The display info of an active prop creature, or nil when it isn't a known one."
  @spec display_info(non_neg_integer()) :: non_neg_integer() | nil
  def display_info(creature_id) do
    case Map.get(all(), creature_id) do
      %{display_info: info} when info > 0 -> info
      _ -> nil
    end
  end

  # HookAsset rows of the invisible box (PRP_Grounded_MediumInvisBox_000, PRP_Grounded_LargeInvisBox_000): the
  # own model of the decor that is a person or an animal. Every other usable decor has a model that shows.
  @invisible_boxes [2152, 3174, 3175]

  # Creature2DisplayInfo of the invisible man and of the invisible ground marker (the doors' own).
  @invisible_display 21_780
  @invisible_displays [@invisible_display, 32_614]

  @doc """
  Who draws a usable decor (a HousingDecorInfo row). The client always draws the decor's own model and the unit's
  over it, so one of the two has to be sent unseen:

    * `:unit`: the decor's own model is the invisible box (the people, animals and mannequins).
    * `:decor`: the decor shows and its unit is only there to be used. A unit's model is mostly another thing (every
      chair's is the same Aurin leaf chair, every lamp's the same candle).
    * `:unit_alone`: the Holo-Targets. Decor and unit have the same model, and only the unit's is the hologram
      (`Creature2ActionSet` 3829, "Target Dummy Shader"); see `Zone.HousingProps.as_seen/2`.
  """
  @spec drawn_by(map()) :: :unit | :decor | :unit_alone
  def drawn_by(%{creature2IdActiveProp: creature} = row) do
    cond do
      Map.get(row, :hookAssetId) in @invisible_boxes -> :unit
      training_dummy?(creature) -> :unit_alone
      true -> :decor
    end
  end

  @doc "The display info a usable decor's unit is sent with, or nil when its creature isn't a known one."
  @spec unit_display(map()) :: non_neg_integer() | nil
  def unit_display(%{creature2IdActiveProp: creature} = row) do
    own = display_info(creature)

    if own == nil or own in @invisible_displays or drawn_by(row) != :decor,
      do: own,
      else: @invisible_display
  end

  # The two player factions (Exile, Dominion).
  @player_factions [167, 166]

  @doc """
  The faction an active prop is sent with: its Creature2's own. 0, which the client gets as Friendly To All
  (219), for one whose row names none.
  """
  @spec faction(non_neg_integer()) :: non_neg_integer()
  def faction(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{factionId: faction}} when is_integer(faction) and faction > 0 -> faction
      _ -> 0
    end
  end

  @doc """
  Is this active prop there to be hit: does its own faction let the players of both sides attack it? The five
  Holo-Target decor (Creature2 65803 to 65807, faction 1277 "Neutral to Players, Friendly to NPCs") are; every
  other active prop is Friendly To All.
  """
  @spec training_dummy?(non_neg_integer()) :: boolean()
  def training_dummy?(creature_id) do
    faction = faction(creature_id)
    faction > 0 and Enum.all?(@player_factions, &Faction.can_attack?(&1, faction))
  end

  @doc "Every active prop: `%{creature_id => %{display_info, name_text_id}}`."
  @spec all() :: %{non_neg_integer() => map()}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        props = load()
        :persistent_term.put({__MODULE__, :all}, props)
        props

      props ->
        props
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/#{@file_name}")

    with {:ok, body} <- File.read(path),
         {:ok, %{"props" => props}} <- Jason.decode(body) do
      Map.new(props, fn {id, p} ->
        {String.to_integer(id), %{display_info: p["display_info"] || 0, name_text_id: p["name_text_id"] || 0}}
      end)
    else
      error ->
        Logger.warning("[Housing] #{@file_name} not loaded (#{inspect(error)}): usable decor spawns nothing")
        %{}
    end
  end
end
