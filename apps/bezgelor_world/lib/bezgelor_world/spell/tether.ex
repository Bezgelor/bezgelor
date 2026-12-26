defmodule BezgelorWorld.Spell.Tether do
  @moduledoc """
  The Tether crowd control (CCState 20): the unit can't go farther than a length from a unit,
  its anchor, while the state lasts. Tether Mine's tether (Spell4 38861) is the one in reach.

  ## Evidence (WildStar64.exe 1.7.8.16042, the client tables)

    * **The length.** 0x45de60 applies a CCState to a unit; for Tether (the case of index 20) it
      sets the unit's `+0x508` to the float at `+0x1c` of the state's CCStateAdditionalData row
      (looked up by 0x4cc920), `dataFloat00`, or, when that is 0, to GameFormula 988 `datafloat0`
      (10 m). The CCStateSet effect names the row in `dataBits07`: of the 1,464 CCStateSet rows
      with a `dataBits07`, 1,430 name a CCStateAdditionalData row of the same state. Tether
      Mine's 84111 (`dataBits00` 20, 7.5 s) names row 193: `dataFloat00` 3.0, a 3 m tether. The
      105 Tether rows name 55 different rows, 0.01 m to 25 m.
    * **The anchor.** ServerEntityCCTetherUnit (0x0881, one uint32; NexusForever: "the TetherUnit
      is the unit from which the tether length is calculated") is stored by its handler
      (0x1403ed870) on the client's own player unit, `+0x50c`. The player's movement update
      (0x3a5583) reads `+0x508`; when it is not 0 it looks up the unit at `+0x50c` (0x3d90d0) and
      hands its position (`+0x11e0`) and the length to the movement as the circle the player is
      held in. So the client leashes its own player; the server must say which unit, and it
      leashes the units it moves (creatures).
    * **The anchor's identity is not in the data.** Tether Mine's tooltip (311984): "The first foe
      that walks into the mine will be Tethered."

  ## What the server does

    * A Tether aura carries `tether: %{anchor_id, anchor_position, length}` (`for_effect/2`): the
      length as above; the anchor is the unit the cast comes from: the trap that set it off
      (`BezgelorWorld.Zone.Traps`, the cast's `origin_unit`), or the anchor unit the zone places for
      it (`to_place/2`, `BezgelorWorld.Zone.TetherAnchors`), else the caster (`anchored/2`).
    * A tethered player is sent ServerEntityCCTetherUnit naming the anchor
      (`Zone.PlayerAuras`); the client holds it in.
    * A tethered creature's moves are cut at the circle (`clamp/2`, `Zone.CreatureCombat`): it may
      move inside it and back towards the anchor, never out of it.

  **Designed** (docs/design/designed-values.md, "Spells: auras and effects"): the anchor (the trap,
  else the caster), the anchor's position taken when the tether lands (a trap does not move), the
  circle measured on the ground (x and z), and a creature caught outside it moving only inwards.
  """

  alias BezgelorData.Store

  @cc_tether 20
  # GameFormula 988 datafloat0: the client's length when the state names no row (0x45e107).
  @default_length_formula 988
  @default_length 10.0
  # GameFormula 646 dataint0: the client's "Tether Anchor" unit.
  @default_anchor_formula 646

  @type t :: %{
          anchor_id: non_neg_integer(),
          anchor_position: {float(), float(), float()},
          length: float()
        }

  @doc "The Tether CCState."
  @spec cc_state() :: non_neg_integer()
  def cc_state, do: @cc_tether

  @doc """
  The tether of a CCStateSet `effect` (Tether) cast by `caster` (a Spell.Unit): anchored on the
  caster until the cast says otherwise (`anchored/2`).
  """
  @spec for_effect(map(), map()) :: t()
  def for_effect(effect, caster) do
    %{anchor_id: caster.guid, anchor_position: caster.position, length: tether_length(effect)}
  end

  @doc """
  The length of a Tether CCStateSet `effect`: its CCStateAdditionalData row's (`dataBits07`)
  `dataFloat00`, else GameFormula 988.
  """
  @spec tether_length(map()) :: float()
  def tether_length(effect) do
    case Store.cc_state_additional_data(Map.get(effect, :dataBits07)) do
      %{dataFloat00: l} when is_number(l) and l > 0 -> l / 1
      _ -> default_length()
    end
  end

  defp default_length do
    case Store.get_game_formula(@default_length_formula) do
      {:ok, %{datafloat0: l}} when is_number(l) and l > 0 -> l / 1
      _ -> @default_length
    end
  end

  @doc """
  `aura` with its tether anchored on `origin` (`%{guid, position}`: the unit the cast comes from),
  when it has a tether and there is an origin; otherwise `aura` as it is.
  """
  @spec anchored(map(), map() | nil) :: map()
  def anchored(%{tether: %{} = tether} = aura, %{guid: guid, position: {_, _, _} = position}),
    do: %{aura | tether: %{tether | anchor_id: guid, anchor_position: position}}

  def anchored(aura, _origin), do: aura

  @doc """
  The anchor unit a Tether of Spell4 `spell4_id` names, or 0: the Creature2 in `dataInt00` of the
  CCStateAdditionalData row (`dataBits07`) of its Tether CCStateSet. Loftite Lob's (53275) row 146
  names the Loftite Tether (51942); Tether Mine's (38861) row 193 names none.
  """
  @spec anchor_creature(non_neg_integer()) :: non_neg_integer()
  def anchor_creature(spell4_id) do
    spell4_id
    |> Store.get_spell4_effects()
    |> Enum.find_value(0, fn effect ->
      with 0x04 <- Map.get(effect, :effectType),
           @cc_tether <- Map.get(effect, :dataBits00),
           %{dataInt00: unit} when is_integer(unit) and unit > 0 <-
             Store.cc_state_additional_data(Map.get(effect, :dataBits07)) do
        unit
      else
        _ -> nil
      end
    end)
  end

  @doc """
  The client's "Tether Anchor", for a Tether whose row names no unit: GameFormula 646 `dataint0`
  (Creature2 33916), or 0. Invulnotron's Tether (76110) names the same row 79 as Tether Bolt's first
  four tiers, and is held to that unit.
  """
  @spec default_anchor_creature() :: non_neg_integer()
  def default_anchor_creature do
    case Store.get_game_formula(@default_anchor_formula) do
      {:ok, %{dataint0: unit}} when is_integer(unit) and unit > 0 -> unit
      _ -> 0
    end
  end

  @doc """
  `aura` marked for its anchor unit to be placed (`tether.place`, the Creature2), when its tether is
  still anchored on its caster (no unit the cast comes from). `place` says whose cast it is:

    * `true`, an unscripted creature's ability (`Zone.CreatureAbilityRotation`): the unit its spell
      names (`anchor_creature/1`); one that names none stays on the creature;
    * `:player`, a player's cast on another unit (the Warrior's Tether Bolt): the unit its spell
      names, else the client's default (`default_anchor_creature/0`);
    * `false`: none.

  The zone places the unit and anchors the tether on it (`Zone.TetherAnchors`).
  """
  @spec to_place(map(), boolean() | :player) :: map()
  def to_place(%{tether: %{anchor_id: anchor} = tether, caster_guid: anchor} = aura, place)
      when place in [true, :player] do
    case {anchor_creature(aura.spell4_id), place} do
      {0, true} -> aura
      {0, :player} -> mark(aura, tether, default_anchor_creature())
      {creature, _} -> mark(aura, tether, creature)
    end
  end

  def to_place(aura, _place), do: aura

  defp mark(aura, _tether, 0), do: aura
  defp mark(aura, tether, creature), do: %{aura | tether: Map.put(tether, :place, creature)}

  @doc "The tether of the first live Tether aura among `auras` (a unit's aura map), or nil."
  @spec active(map(), integer()) :: t() | nil
  def active(auras, now) do
    Enum.find_value(auras || %{}, fn {_id, aura} ->
      case aura do
        %{cc_state: @cc_tether, tether: %{} = tether} ->
          if BezgelorWorld.Spell.Auras.expired?(aura, now), do: nil, else: tether

        _ ->
          nil
      end
    end)
  end

  @doc """
  `position` held within `tether`'s circle: unchanged inside it, else the point of the circle in
  its direction from the anchor (measured on the ground; its height kept).
  """
  @spec clamp({number(), number(), number()}, t() | nil) :: {float(), float(), float()}
  def clamp({x, y, z}, %{anchor_position: {ax, _ay, az}, length: length}) do
    dx = x - ax
    dz = z - az
    d = :math.sqrt(dx * dx + dz * dz)

    if d <= length or d == 0.0,
      do: {x / 1, y / 1, z / 1},
      else: {ax + dx / d * length, y / 1, az + dz / d * length}
  end

  def clamp({x, y, z}, nil), do: {x / 1, y / 1, z / 1}
end
