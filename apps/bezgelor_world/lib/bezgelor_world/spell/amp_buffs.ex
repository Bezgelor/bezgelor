defmodule BezgelorWorld.Spell.AmpBuffs do
  @moduledoc """
  The buffs an AMP gives through its augment spell, which end with the AMP. Pure; `Zone.SpecHooks`
  says which AMPs left and the zone takes the buffs off.

  An AMP's lasting spell (`EldanAugmentation.spell4IdAugment`) often holds no buff itself. It casts one:
  a Proxy row as it goes on (dataBits00), a periodic Proxy row at each tick (dataBits01: 59440, the AMP
  901, casts 61048 every 250 ms), a Proc row when its condition is met ("While above ? shields gain an
  Empower", Boost: 59443 casts 61051). 61051's rows last until removed, so taking 59443 off leaves
  them on. Some go through a spell between: Fortify's proxy holder 78219 picks one of three Defenses,
  and Tactician's 77183 waits 1 s before it casts its buff.

  The rule: when an AMP leaves, the spells its augment reaches through Proc and Proxy rows, at any
  depth, end with it if their rows last until removed. What stays:

    * a spell with a time of its own, which runs out by itself. That includes the Fluff markers that
      hold an AMP's cooldown (Acerbic Injection's 62569, Desperation's 61168, 120 s): ending them would
      let a respec reset the cooldown;
    * a spell something else still on the player casts: an AMP still taken, a stance, a rune set (the
      Eviscerator set casts Blood Rush's 79269 too). Spell Surge's buff 47439 casts Power Surge's 78307, but
      that one ends by its own persistence condition, "has Power Surge's 56725" (prerequisite 36671).

  "Until removed" is read from the effect row (`until_removed?/1`), not from the aura: Energy Pulse's
  79284 has a spell duration of 0xFFFFFFFF ms, so its aura carries an end time about 50 days away.

  Only the player's own auras end. What an AMP put on another unit keeps its own rules: Flame Armor's
  and Frost Armor's proc auras on an ally last while that ally has the Spellslinger's absorb
  (persistence 36838). A known limit: the AMP 541's 61312 is aimed at the units round the player
  (targetFlags 4), lasts until removed and has no persistence condition, so on another unit nothing
  ends it, the AMP's leaving included.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Procs}

  @effect_proc 0x0E
  @effect_proxy 0x1A
  # And ProxyLinearAE and ProxyRandomExclusive: each names the spell it casts in dataBits00 (their dataBits01 is no
  # spell of a tick).
  @effect_proxies [@effect_proxy, 0x13, 0x60]
  @flag_until_removed 0x2
  @endless_duration 0xFFFF_FFFF

  @doc """
  What ends when the augment spells `gone` leave a player whose loadout gives the spells `loadout` and
  who has the auras of the spells `auras` (an AMP that joins in the same change has no aura yet):

    * `buffs` - the until-removed spells only `gone` reaches, whose auras come off;
    * `casts` - those and the spells on the way to them: one of them already under way would put its
      buff on after the AMP left.
  """
  @spec ended([pos_integer()], [pos_integer()], [pos_integer()]) :: %{
          buffs: [pos_integer()],
          casts: [pos_integer()]
        }
  def ended(gone, loadout, auras) do
    reached = reached(gone)
    # An aura the leaving AMP cast is no other source of what it casts in turn.
    others = Enum.reject(auras, &(&1 in gone or MapSet.member?(reached, &1)))
    only = MapSet.difference(reached, reached(loadout ++ others))
    buffs = Enum.filter(only, &until_removed?/1)

    casts =
      Enum.filter(only, fn spell ->
        spell in buffs or Enum.any?(reached([spell]), &(&1 in buffs))
      end)

    %{buffs: Enum.sort(buffs), casts: Enum.sort(casts)}
  end

  @doc "The spells `spells` cast through their Proc and Proxy rows, and those cast in turn (`spells` themselves left out)."
  @spec reached([pos_integer()]) :: MapSet.t(pos_integer())
  def reached(spells), do: walk(Enum.flat_map(spells, &cast_by/1), MapSet.new())

  defp walk([], seen), do: seen

  defp walk([spell | rest], seen) do
    if MapSet.member?(seen, spell),
      do: walk(rest, seen),
      else: walk(cast_by(spell) ++ rest, MapSet.put(seen, spell))
  end

  defp cast_by(spell),
    do:
      for(
        row <- Store.get_spell4_effects(spell),
        id <- casts(spell, row),
        is_integer(id) and id > 0,
        do: id
      )

  # A Proc row on a trigger the server does not fire casts nothing.
  defp casts(spell, %{effectType: @effect_proc} = row) do
    id = Map.get(row, :dataBits01) || 0
    proc = %{trigger: Map.get(row, :dataBits00) || 0, spell4_id: id}

    if Procs.listens?(%{spell4_id: spell, effect_id: Map.get(row, :id), proc: proc}),
      do: [id],
      else: []
  end

  # A Proxy casts dataBits00 at once and, when it is periodic, dataBits01 at each tick (`AuraEffects`).
  defp casts(_spell, %{effectType: @effect_proxy} = row),
    do: [at_once(row) | if(AuraEffects.periodic?(row), do: [Map.get(row, :dataBits01)], else: [])]

  defp casts(_spell, %{effectType: type} = row) when type in @effect_proxies,
    do: [Map.get(row, :dataBits00)]

  defp casts(_spell, _row), do: []

  # dataBits08 1: dataBits00 is a Spell4Base, cast at the caster's tier. An ability's row; no AMP's has it.
  defp at_once(%{dataBits08: 1}), do: 0
  defp at_once(row), do: Map.get(row, :dataBits00)

  @doc "Does a row of the spell last until something removes it (no time on the row, none on the spell)?"
  @spec until_removed?(pos_integer()) :: boolean()
  def until_removed?(spell) do
    endless? =
      case Store.get(:spells, spell) do
        {:ok, spell4} -> (Map.get(spell4, :duration) || 0) in [0, @endless_duration]
        _ -> true
      end

    endless? and
      Enum.any?(Store.get_spell4_effects(spell), fn row ->
        (Map.get(row, :durationTime) || 0) == 0 and
          ((Map.get(row, :flags) || 0) &&& @flag_until_removed) != 0
      end)
  end
end
