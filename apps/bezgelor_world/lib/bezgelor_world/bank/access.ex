defmodule BezgelorWorld.Bank.Access do
  @moduledoc """
  Who may touch the bank right now: the connection side of
  `BezgelorWorld.Bank`. The unit the player opened (interaction type 0x42) is
  kept in the session as `:bank_unit` by `BezgelorWorld.Handler.NpcHandler`;
  every item message that reaches the bank is checked against it here, and the
  answer is a GenericError atom for ServerItemError (the client puts the
  dragged item back). A craft is none of them: it takes its materials and power
  cores out of the bank anywhere (`BezgelorWorld.Crafting`).
  """

  alias BezgelorWorld.{Bank, Interaction, Inventory}

  require Logger

  @doc """
  The player opens a bank by interacting with unit `unit_id`: it must be a
  banker in the zone within reach. `{:ok, session}` with `:bank_unit` set, or
  `{:error, reason}`.
  """
  @spec open(map(), non_neg_integer()) :: {:ok, map()} | {:error, atom()}
  def open(session, unit_id) do
    with {:ok, unit} <- Interaction.unit(session, unit_id) |> or_error(:no_unit),
         true <- Bank.banker?(unit.creature_id) || {:error, :not_a_banker},
         true <- Interaction.in_range?(session, unit.position) || {:error, :too_far} do
      Logger.debug("[Bank] #{session[:character_name]} opened the bank at unit #{unit_id}")

      :telemetry.execute([:bezgelor, :bank, :opened], %{count: 1}, %{
        character_id: session[:character_id],
        unit_id: unit_id
      })

      {:ok, Map.put(session, :bank_unit, unit_id)}
    else
      {:error, _} = error -> error
    end
  end

  @doc "The player's interaction ended or moved on: the bank is closed."
  @spec close(map()) :: map()
  def close(session), do: Map.delete(session, :bank_unit)

  @doc "Is the player's bank open (the banker still in the zone and within reach)?"
  @spec open?(map()) :: boolean()
  def open?(session) do
    case session[:bank_unit] do
      nil ->
        false

      unit_id ->
        case Interaction.unit(session, unit_id) do
          {:ok, unit} ->
            Bank.banker?(unit.creature_id) and Interaction.in_range?(session, unit.position)

          :error ->
            false
        end
    end
  end

  @doc """
  The one rule for every item message: whatever takes an item out of the bank,
  puts one in or uses one up there needs the bank open.

  `places` are all the places the message touches, each as the client names it
  (`%{location:, bag_index:}`) or as the item of the inventory model
  (`%{location:, index:}`); nil (no such item) touches nothing.

  `:ok`, or the GenericError atom to answer with: `:player_busy` with the bank
  closed, the code the client's own check of a move ends in (0x3ad100), and
  `:item_not_valid_for_slot` for a bank bag slot that is not unlocked. Messages
  that stay out of the bank are always `:ok` (no database read).
  """
  @spec check(map(), [map() | nil]) :: :ok | {:error, atom()}
  def check(session, places) do
    touched =
      places |> Enum.reject(&is_nil/1) |> Enum.map(&location/1) |> Enum.filter(&touches_bank?/1)

    cond do
      touched == [] ->
        :ok

      not open?(session) ->
        Logger.warning(
          "[Bank] #{session[:character_name]} touched the bank without a banker in reach"
        )

        {:error, :player_busy}

      true ->
        slots = bag_slots(session)

        if Enum.all?(touched, &slot_unlocked?(&1, slots)),
          do: :ok,
          else: {:error, :item_not_valid_for_slot}
    end
  end

  @doc """
  `check/2` for a message that names one item of the character's by guid.
  """
  @spec check_item(map(), integer(), non_neg_integer()) :: :ok | {:error, atom()}
  def check_item(session, character_id, guid),
    do: check(session, [character_id |> Inventory.load() |> Inventory.get_item_by_guid(guid)])

  @doc "The bank bag slots a connection's character has."
  @spec bag_slots(map()) :: pos_integer()
  def bag_slots(session), do: Bank.Slots.of(session[:character_id]).total

  defp location(%{location: location, index: index}),
    do: %{location: location, bag_index: index}

  defp location(%{location: _, bag_index: _} = location), do: location

  defp touches_bank?(location), do: Bank.touches_bank?(location, location)

  defp slot_unlocked?(%{location: 0, bag_index: index}, slots),
    do: Bank.bag_slot_unlocked?(index, slots)

  defp slot_unlocked?(_location, _slots), do: true

  defp or_error({:ok, _} = ok, _reason), do: ok
  defp or_error(:error, reason), do: {:error, reason}
end
