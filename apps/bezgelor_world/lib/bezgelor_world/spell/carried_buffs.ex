defmodule BezgelorWorld.Spell.CarriedBuffs do
  @moduledoc """
  The buffs and debuffs that go with a player through a change of world, with the time they have left.

  Which ones: those whose spell is persistent, Spell4 propertyFlags 0x08000000. 667 of the client's 66,383 spells have
  the bit: both spells named "Generic Persistent Spell", the flasks, the store's boosts, most Settler depot buffs, five
  of the housing statues, the 24-hour daily rewards, the PvP and PvE Deserter; not food, a mount or most class and quest
  buffs. On a recording of the live game (2015-04-03, https://www.youtube.com/watch?v=waPUKVThWQE) seven buffs, six with
  2 hours to 2 days left and one without a time, are there before and after a ship's loading screen (77:52), a teleport
  and an instance in and out, while the mount's go. The meaning of the bit is read from the names and the company of its
  spells, not from the client's code (docs/design/designed-values.md).

  `of/3` takes them from the player who leaves a zone; the connection keeps them while the client loads
  (`BezgelorProtocol.Teleport`), and the next zone puts them on again (`request/3`, `Spell.Caster`): the client learns
  of a buff from a ServerSpellGo. Only the rows the player had go on, each for its own time left, on the player alone,
  at once and without a cooldown. What else the spell does (a use that counts, a spell it casts) was done when it was
  cast, and whether the player may get it (its apply conditions) was asked then.

  The persistent buffs of a house's statues, Warhorn and Corrupted Laboratory end at the entry of a dungeon, an
  adventure or a raid (`admitted/2`): "Housing buffs are now removed when entering dungeons, adventures, and raids"
  (patch 1.0.9, July 2014).

  Of the 118 persistent spells whose effects last until removed only those a player puts on themselves and that belong
  to no place go along: the store toys' body auras and one vanity look. The others stay behind, among them a
  boss's realm, a teleport lockout or a quest's marker, which nothing in the next world would take off.
  """

  import Bitwise

  alias BezgelorData.Store

  require Logger

  # Spell4 propertyFlags.
  @persistent 0x0800_0000
  # "Housing Statue Buff" and "Housing Warhorn Buff", those of them that are persistent, and the Corrupted
  # Laboratory's.
  @housing [
    31_164,
    31_239,
    31_242,
    31_249,
    31_250,
    63_540,
    63_541,
    63_543,
    63_544,
    63_545,
    63_546,
    73_300
  ]
  # The Flask of Experience: data extracted before the extractor kept the bit has no casting row for it.
  @probe 52_848
  # Lasting until removed, put on by the player: "MTX Store - [Toy] - ... - Body Aura", "Essence of the Spinebreaker -
  # Marauder Illusion" (a vanity reward of Levian Bay).
  @worn Enum.to_list(88_394..88_403) ++ [79_552]
  # Less than this left: not worth putting on.
  @min_remaining_ms 1_000

  @typedoc "One application: its spell, its stacks, and when each of its rows (Spell4Effects id) ends, nil when removed."
  @type t :: %{
          optional(:ticks) => %{pos_integer() => integer()},
          spell4_id: pos_integer(),
          stacks: pos_integer(),
          rows: %{pos_integer() => integer() | nil}
        }

  @doc "Does a buff of the spell go through a change of world?"
  @spec persistent?(pos_integer()) :: boolean()
  def persistent?(spell4_id),
    do: ((Store.get_spell4_casting(spell4_id)[:propertyFlags] || 0) &&& @persistent) != 0

  @doc """
  What `auras` (a player's container, `Spell.Auras`) carries at `now`, the oldest first. The spells in `except` are put
  on again by somebody else.
  """
  @spec of(map(), integer(), [pos_integer()]) :: [t()]
  def of(auras, now, except \\ []) do
    auras
    |> Map.values()
    |> Enum.filter(fn aura ->
      left?(aura[:expires_at], now) and (aura[:expires_at] != nil or aura.spell4_id in @worn) and
        aura.spell4_id not in except and persistent?(aura.spell4_id)
    end)
    |> Enum.group_by(&{&1.spell4_id, &1[:cast_key]})
    |> Enum.sort_by(fn {{spell4_id, _}, rows} ->
      {rows |> Enum.map(&(&1[:applied_at] || 0)) |> Enum.min(), spell4_id}
    end)
    |> Enum.map(fn {{spell4_id, _}, rows} ->
      %{
        spell4_id: spell4_id,
        stacks: rows |> Enum.map(&(&1[:stacks] || 1)) |> Enum.max(),
        rows: Map.new(rows, &{&1.effect_id, &1.expires_at}),
        ticks: for(row <- rows, is_integer(row[:next_tick_at]), into: %{}, do: {row.effect_id, row.next_tick_at})
      }
    end)
  end

  @doc "What of `carried` comes into an instance of `kind` (`BezgelorData.Instances.kind/1`; nil for any other world)."
  @spec admitted([t()], atom() | nil) :: [t()]
  def admitted(carried, kind) when kind in [:dungeon, :adventure, :raid],
    do: Enum.reject(carried, &(&1.spell4_id in @housing))

  def admitted(carried, _kind), do: carried

  @doc "At start-up: one line in the log when the extracted data lacks the Flask of Experience's bit: some buffs then end."
  @spec check_data() :: :ok
  def check_data do
    if match?({:ok, _}, Store.get(:spells, @probe)) and not persistent?(@probe),
      do:
        Logger.warning(
          "[CarriedBuffs] Spell4Casting.json lacks persistent spells: their buffs end at a change of world. " <>
            "Extract the client's tables again (tools/extract/README.md)"
        )

    :ok
  end

  @doc "The cast that puts `carried` on the player `guid` again (`Spell.Caster.cast/5`), or nil when its time is up."
  @spec request(t(), non_neg_integer(), integer()) :: map() | nil
  def request(%{spell4_id: spell4_id, rows: rows, stacks: stacks} = buff, guid, now) do
    left =
      for {row, ends} <- rows,
          left?(ends, now),
          into: %{},
          do: {row, if(ends, do: ends - now, else: 0)}

    # (single_press: a spell with a second press, Void Slip 58428, does not open its window again.)
    if left != %{},
      do: %{
        spell4_id: spell4_id,
        target_id: guid,
        user_initiated: false,
        single_press: true,
        carried_rows: left,
        carried_ends: rows,
        carried_ticks: Map.get(buff, :ticks, %{}),
        carried_stacks: stacks
      }
  end

  defp left?(nil, _now), do: true
  defp left?(ends, now), do: ends - now >= @min_remaining_ms

  @doc "`aura` of a carried cast: with the stacks it had (`:carried`), so that it lands with them and as nothing new."
  @spec mark(map(), map()) :: map()
  def mark(aura, %{carried_ends: %{} = ends, carried_stacks: stacks} = cast) do
    marked = Map.merge(aura, %{carried: stacks, carried_until: Map.fetch!(ends, aura.effect_id)})

    case get_in(cast, [:carried_ticks, aura.effect_id]) do
      nil -> marked
      at -> Map.put(marked, :carried_tick, at)
    end
  end

  def mark(aura, _cast), do: aura

  @doc """
  The rows a cast runs: with `carried` (`request/3`) only those, for the time each has left, on the caster and without
  asking its apply conditions again.
  """
  @spec rows([map()], %{pos_integer() => non_neg_integer()} | nil) :: [map()]
  def rows(effects, nil), do: effects

  def rows(effects, carried) do
    for %{id: id} = row <- effects, ms = carried[id] do
      Map.merge(row, %{
        durationTime: ms,
        delayTime: 0,
        targetFlags: 1,
        prerequisiteIdCasterApply: 0,
        prerequisiteIdTargetApply: 0
      })
    end
  end
end
