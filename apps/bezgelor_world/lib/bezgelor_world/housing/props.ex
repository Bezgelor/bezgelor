defmodule BezgelorWorld.Housing.Props do
  @moduledoc """
  The creatures of usable decor (HousingDecorInfo.`creature2IdActiveProp`) with
  their display info, from `apps/bezgelor_data/priv/data/housing_props.json`
  (`tools/housing/generate_props.py`). Loaded once into `:persistent_term`; a
  missing file means no usable decor spawns anything.
  """

  import Bitwise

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

  # Decor 2464 and the unit use the same microphone model. Match HookAsset 590 (0.333)
  # when drawing the placed unit with Creature2DisplayInfo 27637 (1.0).
  @caroling_microphone 72_513
  @microphone_scale 0.333

  @doc """
  Who draws a usable decor (a HousingDecorInfo row). The client always draws the decor's own model and the unit's
  over it, so one of the two has to be sent unseen:

    * `:unit`: the decor's own model is the invisible box (the people, animals and mannequins).
    * `:decor`: the decor shows and its unit is only there to be used. A unit's model is mostly another thing (every
      chair's is the same Aurin leaf chair, every lamp's the same candle).
    * `:unit_alone`: the Holo-Targets and the caroling microphone. The model is the same, but only the
      unit has the hologram shader or the microphone's ribbons. See `Zone.HousingProps.as_seen/2`.
  """
  @spec drawn_by(map()) :: :unit | :decor | :unit_alone
  def drawn_by(%{creature2IdActiveProp: creature} = row) do
    cond do
      Map.get(row, :hookAssetId) in @invisible_boxes -> :unit
      creature == @caroling_microphone or training_dummy?(creature) -> :unit_alone
      true -> :decor
    end
  end

  # Creature2 activationFlags: a house door, any decor that is used itself, a unit that can be sat on.
  @door_flag 0x4
  @used_flag 0x400
  @chair_flag 0x200000

  # Creature2 CreationTypeEnum MailBox.
  @mailbox 12

  # The generic Activate spell: it counts the use and does nothing else.
  @activate 1817

  @doc """
  What using a decor (a HousingDecorInfo row) does to the decor itself, from its creature's `activationFlags`:

    * `:sit`: a seat. The player sits on it (`BezgelorWorld.Handler.ChairHandler`).
    * `:switch`: a lamp, a gate, a cage, a screen. It changes between its two states (`Zone.HousingProps.used/2`).
    * `:mailbox`: a mailbox, by its creature's `CreationTypeEnum`. The player reads and sends mail at it
      (`BezgelorWorld.Handler.MailHandler`, which looks for a unit of that type).
    * `nil`: nothing. The decor is only the place of its unit (a candy bowl, a person), its unit has a spell that is
      the use (the Shade Trap, the Smoldering Doll, the Redmoon Terror teleporter), or it is a house door, which has its
      own units (`Zone.HousingDoors`).

  The unit of a decor that is used itself is bound to the decor (`active_prop_id`, `socket_id`), as the captured
  benches, doors and mailboxes of the world are to their props: the unit then has the decor's seat and its states. With
  only the invisible man's model, which has neither, no request to sit down came from a client.
  """
  @spec used_as(map()) :: :sit | :switch | :mailbox | nil
  def used_as(%{creature2IdActiveProp: creature} = row) do
    flags = activation_flags(creature)

    cond do
      drawn_by(row) == :decor and entity_type(creature) == @mailbox -> :mailbox
      drawn_by(row) != :decor or (flags &&& @used_flag) == 0 or (flags &&& @door_flag) != 0 -> nil
      (flags &&& @chair_flag) != 0 -> :sit
      creature_field(creature, :spell4IdActivate00) in [0, @activate] -> :switch
      true -> nil
    end
  end

  defp activation_flags(creature_id), do: creature_field(creature_id, :activationFlags)

  @doc "The entity type an active prop's Creature2 names (`CreationTypeEnum`): Simple (10) for nearly all of them."
  @spec entity_type(non_neg_integer()) :: non_neg_integer()
  def entity_type(creature_id), do: creature_field(creature_id, :CreationTypeEnum)

  defp creature_field(creature_id, field) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{^field => value}} when is_integer(value) -> value
      _ -> 0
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

  @doc "Keep the placed microphone at its decor's apparent size. Other units keep their own size."
  def unit_scale(@caroling_microphone, scale) when is_number(scale) and scale > 0,
    do: @microphone_scale * scale

  def unit_scale(_, _), do: 1.0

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
