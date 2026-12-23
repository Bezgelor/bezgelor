defmodule BezgelorData.UnitFlags do
  @moduledoc """
  The unit flags a creature is shown with right after it is created (ServerUnitFlags).

  `priv/data/creature_unit_flags.json` holds, per Creature2 id, only the bits the server adds to
  or takes from the client's own columns: `[flags_added, flags_removed, ui_added, ui_removed]`.
  The columns themselves (`Creature2.flags`, `uiFlags`) come from the extracted table and are
  not in the repository. A creature without an entry, or without a table row, has none. Read once.

  Designed entries (`@designed`, docs/design/designed-values.md) are added to the file's and take
  its place for the same creature.
  """

  import Bitwise

  alias BezgelorData.Store

  @file_name "creature_unit_flags.json"

  # Designed (docs/design/designed-values.md, "A Frosty Request (5588): the snow mound is a
  # selectable unit"): Avanti's Snow Mound (Creature2 25165), the target of the unit-target Build Snowlopp
  # (Spell4 30858, objective 8393), loses uiFlags 0x80. Its row (uiFlags 0xAF, no AnimState
  # prerequisite, no activation) makes the client's mouse pick skip it (0x1403a2290 through
  # 0x14046c6a0), so it could never be selected (#954). Of the creatures named by a unit-target
  # SpellSuccess objective, it is the only one left with no way to be picked.
  # It also loses flags bit 0: the client's cast check (0x1403b2240 through 0x1403b44b0) refuses a
  # unit whose flag word has bit 0 ("Invalid Target", Spell4CastResult 89) unless the spell is the
  # unit's own activation spell (0x14046c580) or the unit is in the spell's cast group; Build
  # Snowlopp is neither, and the mound has no activation spell.
  #
  # Designed likewise (docs/design/designed-values.md, "Walking on Eggshells (5536): the Squirg Egg is a
  # selectable unit"): the Squirg Egg (Creature2 24352), the "Squash" target of objectives 8282 and 8538
  # (`ObjectiveRules`), is a row of the same kind (uiFlags 0xAF, no activation), so a player in the Squirg
  # Cave could neither click nor target it (Q&A of the 1.2.4 test, T-SQUIRG). It loses uiFlags 0x80 too, and
  # flags bit 0 as the mound does (its row flags are 0x4011, so bit 0 is set and a cast on it is refused).
  #
  # Designed likewise (docs/design/designed-values.md, "Storm the Gates (4670): the Mark IX Rocket Bike stays
  # selectable"): the Mark IX Rocket Bike (Creature2 17195) loses uiFlags 0x80 only. Its row ties it to the quest
  # (questAnimStateId 4670, questAnimObjectiveIndex 0), so the client treats it as available only while objective
  # 0 ("Get on the bike", 6492) is unfinished (0x1405a8b30); once it is done, or at a step past it, the mouse
  # pick skips the bike and a pilot who left it cannot take it again. Without 0x80 the pick never skips it, but
  # the client still sets no activation (no gear, no F) for a unit whose quest step is closed (0x140479560 returns
  # when 0x14046c4d0 marked it so): the bike is used only while objective 0 is open. Flags bit 0 stays: the cast on
  # it is its own activation spell.
  #
  # Designed likewise (docs/design/designed-values.md, "The Assault on Kel Voreth"): the Chain Base (Creature2 30803) of
  # "Destroy the Chain Bases" (public event objective 683) loses flags bit 0, as the mound does: its row flags are 0x4011,
  # so the client refuses a cast on it whatever its faction. Its uiFlags (0x2F) have no 0x80: the mouse picks it.
  @designed %{
    25_165 => [0, 1, 0, 0x80],
    24_352 => [0, 1, 0, 0x80],
    17_195 => [0, 0, 0, 0x80],
    30_803 => [0, 1, 0, 0]
  }

  @doc "`{flags, ui_flags}` for a Creature2 id, or nil."
  @spec get(non_neg_integer() | nil) :: {non_neg_integer(), non_neg_integer()} | nil
  def get(creature_id) when is_integer(creature_id) do
    with [add, remove, ui_add, ui_remove] <- Map.get(all(), creature_id),
         {:ok, row} <- Store.get_creature_full(creature_id) do
      {combine(Map.get(row, :flags), add, remove), combine(Map.get(row, :uiFlags), ui_add, ui_remove)}
    else
      _ -> nil
    end
  end

  def get(_creature_id), do: nil

  # Creature2 uiFlags 0x20: the client shows no nameplate (`Unit:ShouldShowNamePlate`).
  @no_nameplate 0x20

  @doc """
  `{flags, ui_flags}` the creature is shown with (`get/1`, else its own columns), or nil without
  a table row. With `nameplate: false` the UI flags also hide its nameplate (0x20).
  """
  @spec shown(non_neg_integer() | nil, keyword()) :: {non_neg_integer(), non_neg_integer()} | nil
  def shown(creature_id, opts \\ []) do
    flags =
      get(creature_id) ||
        case is_integer(creature_id) && Store.get_creature_full(creature_id) do
          {:ok, row} -> {Map.get(row, :flags) || 0, Map.get(row, :uiFlags) || 0}
          _ -> nil
        end

    case {flags, Keyword.get(opts, :nameplate, true)} do
      {{f, ui}, false} -> {f, ui ||| @no_nameplate}
      {flags, _} -> flags
    end
  end

  defp combine(column, add, remove), do: ((column || 0) ||| add) &&& bnot(remove) &&& 0xFFFFFFFF

  @doc "Every entry: `%{creature_id => [add, remove, ui_add, ui_remove]}`."
  @spec all() :: %{non_neg_integer() => [non_neg_integer()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        all = Map.merge(load(), @designed)
        :persistent_term.put({__MODULE__, :all}, all)
        all

      all ->
        all
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"creature_unit_flag_bits" => rows}} <- Jason.decode(body) do
      for {id, bits} <- rows, {creature, ""} <- [Integer.parse(id)], into: %{}, do: {creature, bits}
    else
      _ -> %{}
    end
  end
end
