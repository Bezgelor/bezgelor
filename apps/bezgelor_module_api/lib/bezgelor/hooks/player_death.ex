defmodule Bezgelor.Hooks.PlayerDeath do
  @moduledoc """
  Hook `player_death` (filter, cold; and an event): a character has just died, before the resurrection dialog is sent. A filter may
  set

    * `xp_loss`: a share of the character's current level, 0.0 (none) to 1.0. Core takes that much experience, never
      below the start of the level, so a death never costs a level;
    * `message`: a line told to the character in the chat.

  The same payload, as the filters left it, is then sent as the event `player_death`, for a module that records the
  death: a filter itself must not write to the database.

  `cause` is `:creature`, `:player` (a pet counts as its owner), `:fall`, `:stuck` (the Stuck? button or `/stuck`),
  `:gm` (a Game Master's command) or `:unknown`. A duel stops at 1 health, so it never causes a death. `place` is
  `:open`, `:instance` or `:pvp`. `killer` says who, when it is known.
  """

  @enforce_keys [:character_id]
  defstruct [
    :character_id,
    :name,
    :level,
    :realm_id,
    :place,
    :world_id,
    :zone_id,
    :killer,
    cause: :unknown,
    xp_loss: 0.0,
    message: nil
  ]

  @type killer :: %{
          type: :creature | :player,
          name: String.t() | nil,
          creature_id: non_neg_integer() | nil,
          character_id: integer() | nil
        }

  @type t :: %__MODULE__{
          character_id: integer(),
          name: String.t() | nil,
          level: pos_integer() | nil,
          realm_id: integer() | nil,
          place: :open | :instance | :pvp | nil,
          world_id: non_neg_integer() | nil,
          zone_id: non_neg_integer() | nil,
          killer: killer() | nil,
          cause: :creature | :player | :fall | :stuck | :gm | :unknown,
          xp_loss: number(),
          message: String.t() | nil
        }

  @doc "Core's bounds: the loss is a share from 0 to 1 and the message a text; only these two can be changed."
  @spec sanitize(t(), t()) :: t()
  def sanitize(%__MODULE__{} = after_filter, %__MODULE__{} = before) do
    %{before | xp_loss: share(after_filter.xp_loss), message: text(after_filter.message)}
  end

  defp share(loss) when is_number(loss), do: loss |> max(0.0) |> min(1.0)
  defp share(_), do: 0.0

  defp text(message) when is_binary(message) and message != "", do: message
  defp text(_), do: nil
end
