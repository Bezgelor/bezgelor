defmodule BezgelorProtocol.Holomark do
  @moduledoc """
  A guild's holomark on its members: the emblem projected at the back and over the shoulders. It is seven
  item visuals of the player (NexusForever `GuildManager.UpdateHolomark`), in the slots the client's
  ItemSlot.tbl names GuildStandard*:

    * the guild's three standard parts, each part's ItemDisplay (`GuildStandardPart.itemDisplayIdStandard`):
      scan lines 52, background icon 54, foreground icon 55 (Item2Type.tbl puts these displays in these slots);
    * the projector 56 (ItemDisplay 5411, "AMR_Guild_000_Top");
    * where it is shown: the back 61, the left shoulder 62 and the right shoulder 63, each with a display for
      the near and for the far distance ("AMR_Guild_000_Back", "AMR_Guild_000_Back_Near" and so on).

  The player chooses the places and the distance in the character window (ClientGuildHolomarkUpdate); the
  choice is kept in the character's flags. The client reads the same bits (`GameLib.GetGuildHolomarkVisible`,
  0x1406f9e90, and `GetGuildHolomarkDistance`, 0x1406f9fb0).
  """

  import Bitwise

  @hide_left 0x0020
  @hide_right 0x0040
  @hide_back 0x0080
  @near 0x0200

  @scan_lines 52
  @background 54
  @foreground 55
  @projector {56, 5411}

  # {slot, the flag that hides it, far display, near display}
  @places [
    {61, @hide_back, 5580, 7163},
    {62, @hide_left, 5581, 7164},
    {63, @hide_right, 5582, 7165}
  ]

  @typedoc "The GuildStandardPart ids of a guild's holomark."
  @type standard :: %{
          background: non_neg_integer(),
          foreground: non_neg_integer(),
          scan_lines: non_neg_integer()
        }

  @doc "The character flags the holomark choice uses."
  @spec flag_mask() :: non_neg_integer()
  def flag_mask, do: @hide_left ||| @hide_right ||| @hide_back ||| @near

  @doc "The character flags of a ClientGuildHolomarkUpdate."
  @spec flags(map()) :: non_neg_integer()
  def flags(%{left_hidden: left, right_hidden: right, back_hidden: back, near: near}) do
    for {true, flag} <- [
          {left, @hide_left},
          {right, @hide_right},
          {back, @hide_back},
          {near, @near}
        ],
        reduce: 0 do
      acc -> acc ||| flag
    end
  end

  @doc """
  The item visuals `{slot, display_id, colour_set_id, dye_data}` of a member of a guild with this `standard`
  and these character flags; none without a standard.
  """
  @spec visuals(standard() | nil, non_neg_integer() | nil) :: [
          {non_neg_integer(), non_neg_integer(), 0, 0}
        ]
  def visuals(nil, _flags), do: []

  def visuals(standard, flags) do
    flags = flags || 0

    parts =
      for {slot, part} <- [
            {@scan_lines, standard.scan_lines},
            {@background, standard.background},
            {@foreground, standard.foreground}
          ],
          display = display(part),
          do: {slot, display}

    places =
      for {slot, hidden, far, near} <- @places,
          (flags &&& hidden) == 0,
          do: {slot, if((flags &&& @near) == 0, do: far, else: near)}

    if parts == [],
      do: [],
      else: for({slot, display} <- parts ++ [@projector | places], do: {slot, display, 0, 0})
  end

  defp display(part_id) do
    case BezgelorData.Store.get_guild_standard_part(part_id || 0) do
      {:ok, %{itemDisplayIdStandard: display}} when display > 0 -> display
      _ -> nil
    end
  end
end
