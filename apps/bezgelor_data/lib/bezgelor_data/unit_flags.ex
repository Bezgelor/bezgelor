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

  # Designed (docs/design/designed-values.md, "Walking on Eggshells (5536, 5723): the Squirg
  # Egg is a selectable unit"): the Squirg Egg (Creature2 24352), the "Squash" target of objectives 8282 and 8538
  # (`ObjectiveRules`), has uiFlags 0xAF, no AnimState prerequisite and no activation, so the client's mouse
  # pick skips it (0x1403a2290 through 0x14046c6a0): a player in the Squirg Cave could neither click nor target
  # it (Q&A of the 1.2.4 test, T-SQUIRG). It loses uiFlags 0x80, and flags bit 0: the client's cast check
  # (0x1403b2240 through 0x1403b44b0) refuses a unit whose flag word has bit 0 ("Invalid Target",
  # Spell4CastResult 89) unless the spell is the unit's own activation spell (0x14046c580) or the unit is in
  # the spell's cast group.
  #
  # Designed likewise (docs/design/designed-values.md, "Storm the Gates (4670): the Mark IX Rocket Bike stays
  # selectable"): the Mark IX Rocket Bike (Creature2 17195) loses uiFlags 0x80 only. Its row ties it to the quest
  # (questAnimStateId 4670, questAnimObjectiveIndex 0), so the client treats it as available only while objective
  # 0 ("Get on the bike", 6492) is unfinished (0x1405a8b30); once it is done, or at a step past it, the mouse
  # pick skips the bike and a pilot who left it cannot take it again. Without 0x80 the pick never skips it, but
  # the client still sets no activation (no gear, no F) for a unit whose quest step is closed (0x140479560 returns
  # when 0x14046c4d0 marked it so): the bike is used only while objective 0 is open; the server opens it again
  # for a player who got off (`BezgelorWorld.Zone.PlayerQuests.ride_steps/1`). Flags bit 0 stays: the cast on it is
  # its own activation spell.
  #
  # Designed likewise (docs/design/designed-values.md, "Rowsdower at Stake (7000): the Rowsdowers show their
  # health"): the file adds uiFlags 0x21 to the wild Rowsdower (32882) and to the quest's own (33385). Neither is sent
  # 0x1: with it the client gives no health for the unit (`Unit:GetHealth` is nil), so no target frame, no health bar on
  # the nameplate, and empty rings with the form's placeholder "44" in the holdout window for the Rowsdowers a run
  # defends. A recording of the released game shows both with a target frame and a health bar. 0x20 hides the nameplate
  # unless the unit is the target (Nameplates.lua): the recording shows the wild one so, and the quest's own with its
  # name while another unit or none is targeted (6:45 to 6:51), so only the wild one keeps it.
  #
  # Designed likewise (docs/design/designed-values.md, "The Assault on Kel Voreth"): the Chain Base (Creature2 30803) of
  # "Destroy the Chain Bases" (public event objective 683) loses flags bit 0, as the mound does: its row flags are 0x4011,
  # so the client refuses a cast on it whatever its faction. Its uiFlags (0x2F) have no 0x80: the mouse picks it.
  #
  # Designed likewise (docs/design/designed-values.md, "Special Delivery: the supplies have a name overhead"): the
  # three supplies of the Whitevale daily Special Delivery (Creature2 26429, 26667, 26668) lose uiFlags 0x80 and
  # 0x20. Their rows are tied to the Exile quest (questAnimStateId 5837), so for a player with the Dominion quest
  # 9105 the client offers no activation, does not let the mouse pick them and draws no name: nothing told
  # them from the town's other barrels (#1197). They are picked up by walking up to them
  # (`ObjectiveRules.stand_in_pickup?/1`); without the two bits they can be selected and bear their name.
  #
  # Designed likewise (docs/design/designed-values.md, "The Malgrave Trail", the hostages of Nelly's Fill-'Em-Up): the
  # Hostages (Creature2 19735, 19736) lose uiFlags 0x80 only. Their row (uiFlags 0xA0, no AnimState prerequisite) makes
  # the client leave them out before it reads the event objective that names them (0x140479560 through 0x14046c6a0), so
  # none of the ten could be freed. Their own activation spell, Free Hostage (28135), still opens by its prerequisite
  # alone (12421: objective 58 is active).
  #
  # Designed likewise (docs/design/designed-values.md, "Anti-Primal Antics"): the Anti-Primal Custodial Suit Charger
  # (Creature2 70437) loses uiFlags 0x80. With it the client gives a unit its activate spell only while the unit's
  # AnimState prerequisite or quest state holds (0x140479560 returns none unless 0x14046c4d0 found one that does), and
  # its row has neither: questAnimObjectiveIndex says every step (0xFFFFFFFF), but questAnimStateId is 0.
  @designed %{
    24_352 => [0, 1, 0, 0x80],
    17_195 => [0, 0, 0, 0x80],
    19_735 => [0, 0, 0, 0x80],
    19_736 => [0, 0, 0, 0x80],
    26_429 => [0, 0, 0, 0xA0],
    26_667 => [0, 0, 0, 0xA0],
    26_668 => [0, 0, 0, 0xA0],
    70_437 => [0, 0, 0, 0x80],
    30_803 => [0, 1, 0, 0],
    32_882 => [0, 0, 0x20, 0],
    33_385 => [0, 0, 0, 0],
    # Snowtron Smash shows hits left as health. Keep Thayd's first-word addition from the file.
    70_852 => [0, 0, 0, 0x1],
    70_853 => [0x40000000, 0, 0, 0x1]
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
