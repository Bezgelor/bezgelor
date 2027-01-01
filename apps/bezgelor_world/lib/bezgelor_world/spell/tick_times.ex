defmodule BezgelorWorld.Spell.TickTimes do
  @moduledoc """
  When the periodic effects of players tick: a row (Spell4Effects with a `tickTime`) ticks at its own `delayTime` after
  the cast lands, and every `tickTime` from then on. With a `delayTime` of 0 the first tick comes as the effect lands and
  one more comes as it ends: Eviscerator (0 / 500 / 2000 ms) ticks 5 times, not 4. That holds for damage, heals, shields,
  resources and periodic proxies alike.

  Read off retail combat logs; docs/design/designed-values.md, "Periodic effects of players tick by their row", has the
  counts and says what is measured, derived and designed.

  **Players only.** `by_row?/1` is the one place that says whose effects follow this rule. The effects of creatures keep
  the older one (`Spell.Auras.first_tick/2`: the first tick one `tickTime` after the landing), although the logs show the
  same rule for them. To give it to them as well, let `by_row?/1` answer true for every caster, and drop
  `Spell.Auras.late_start/2` with it.

  The fields of the classes that hurt or heal who stands in them have their ticks from `Spell.GroundField.ticks/2`.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Faction

  # Delayed rows that last their delay and their duration, so that a tick comes at the end too: N + 1 ticks, as every row
  # without a delay has. Other delayed rows last their duration, with N ticks: measured for Chemical Burn (60765), Mending
  # Probes (41334, 60170 to 60177), Protection Probes (60416), Nano Virus (70744 to 70749, 78915 to 78918, 79002), Haunt
  # (80416), Charged Shot (77175), Mortar Strike (77145), Assassin (82511) and Speed of the Void (70838), and taken for the
  # ones nobody measured. No column of the client's tables tells the two kinds apart, so the measured ones are listed.
  @ticks_at_its_end [
    # Venom (weapon rune)
    81_827,
    # Healing Aura (Spellslinger), Vitality Burst's tier 8 bonus
    57_340,
    83_512,
    83_513,
    83_514,
    # Transfusion, Attrition's Focus (Medic)
    60_902,
    60_756,
    # Hemorrhage (Eldan Gauntlets), Recharge (item special)
    64_974,
    54_084,
    # Personal Defense Unit, Code Red (Engineer)
    55_746,
    55_095,
    # Stay Afloat (Stalker)
    61_036,
    # The healing potion
    87_524
  ]

  # Spell4Effects flags: the row lasts until it is removed (a field's row on who stands in it).
  @until_removed 0x2

  @doc """
  Do the periodic effects of `caster` (a `Spell.Unit` map) tick by their rows? A player's do, and those of what a player
  owns (`owner_guid`: pets, companions, bots, clones). A player's traps, mines and fields cast with the player as their caster.
  """
  @spec by_row?(map() | nil) :: boolean()
  def by_row?(%{} = caster), do: Faction.player_side?(caster)
  def by_row?(_caster), do: false

  @doc "`spell4` as `caster` casts it: `held/1` applies to it when its rows tick by themselves."
  @spec cast_by(map(), map()) :: map()
  def cast_by(spell4, caster),
    do: if(by_row?(caster), do: Map.put(spell4, :ticks_by_row, true), else: spell4)

  @doc """
  How long a cast waits before it lands, from the rows of its spell: the earliest `delayTime`. A row that ticks waits its
  delay by itself, so when such a row alone is the earliest the cast waits for nothing: its delay would count twice (Venom's
  first tick at 2 s instead of 1). A later row then waits its own time as well: a healing potion (35001) heals from 1 s on
  and blooms at 6 s. Where another row is as early or earlier, the cast waits for that one (Assassin, 82511: 15 ms).
  """
  @spec held([map()]) :: non_neg_integer()
  def held(rows) do
    {ticking, others} = Enum.split_with(rows, &ticks?/1)
    first = ticking |> Enum.map(&delay/1) |> Enum.min(fn -> nil end)
    other = others |> Enum.map(&delay/1) |> Enum.min(fn -> nil end)

    # (nil, no such row, is later than any number)
    if first < other, do: 0, else: other || 0
  end

  @doc """
  When `aura` ticks, counted from its landing: `first` tick, how much `longer` than its duration it lasts, whether a tick
  due just as it ends comes (`at_end?`), and the `last` tick of a row that says how often it casts (`last/2`). nil for an
  aura that does not tick by its row (`by_row?/1`).
  """
  @spec of(map()) ::
          %{
            first: non_neg_integer(),
            longer: non_neg_integer(),
            at_end?: boolean(),
            last: non_neg_integer() | nil
          }
          | nil
  def of(%{periodic: %{caster: caster} = periodic, spell4_id: spell4_id} = aura) do
    if by_row?(caster) do
      rows = Store.get_spell4_effects(spell4_id)

      # (the table's own row: the aura's may be bounded by its spell's duration, `Spell.AuraEffects.bounded/2`)
      row =
        Enum.find(rows, &(Map.get(&1, :id) == aura[:effect_id])) || Map.get(periodic, :effect) ||
          %{}

      first = max(delay(row) - held(rows), 0)

      %{
        first: first,
        longer: longer(spell4_id, row),
        last: last(row, first),
        at_end?: not item_field?(Map.get(periodic, :spell4), row)
      }
    end
  end

  def of(_aura), do: nil

  @doc "How much longer than its durationTime the row `row` of `spell4_id` lasts, in ms."
  @spec longer(pos_integer(), map()) :: non_neg_integer()
  def longer(spell4_id, row) when spell4_id in @ticks_at_its_end do
    if ticks?(row) and (Map.get(row, :durationTime) || 0) > 0,
      do: max(delay(row) - held(Store.get_spell4_effects(spell4_id)), 0),
      else: 0
  end

  def longer(_spell4_id, _row), do: 0

  # That a periodic Proxy row's dataBits04 is how often it casts is derived. 129 of the 1,588 such rows hold a number (not 0
  # or 0xFFFFFFFF), 57 of them duration / tick, and 45 of those are Mental Boon's: 12, for 500 ms in 6 s. The logs show no
  # thirteenth cast as it ends (its tier 8: 12 in 15 of 23 series). Read only where it takes that tick off, which it does for
  # two toys as well (79520, 83524); what a smaller number does nobody measured.
  @effect_proxy 0x1A
  defp last(
         %{effectType: @effect_proxy, dataBits04: casts, durationTime: ms, tickTime: tick},
         first
       )
       when is_integer(casts) and casts > 0 and casts == div(ms, tick),
       do: first + (casts - 1) * tick

  defp last(_row, _first), do: nil

  # The field of an item or a rune (a base of no class) has no tick as it ends when its first one comes at once:
  # Soothing Light (81995) and Guardian Angel (82184) tick 5 and 12 times in 5 and 12 s.
  defp item_field?(%{base_spell_id: base}, row) do
    delay(row) == 0 and (Map.get(row, :durationTime) || 0) == 0 and
      band(Map.get(row, :flags) || 0, @until_removed) != 0 and
      match?({:ok, %{classIdPlayer: 0}}, Store.get_spell4_base(base))
  end

  defp item_field?(_spell4, _row), do: false

  defp ticks?(row), do: (Map.get(row, :tickTime) || 0) > 0
  defp delay(row), do: Map.get(row, :delayTime) || 0
end
