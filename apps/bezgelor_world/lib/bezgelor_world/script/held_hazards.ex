defmodule BezgelorWorld.Script.HeldHazards.Index do
  @moduledoc "How the records of `held_attacks.json` become what is held (`BezgelorWorld.Script.HeldHazards`)."

  @doc "The list's `places`: `%{world id => %{normal: scale, veteran: scale | nil, except: Creature2 ids}}`."
  @spec places(map()) :: %{pos_integer() => %{normal: float(), veteran: float() | nil, except: [pos_integer()]}}
  def places(list) do
    Map.new(list["places"], fn p ->
      {p["world_id"], %{normal: p["scale"] / 1, veteran: p["veteran"] && p["veteran"] / 1, except: p["except"]}}
    end)
  end

  @doc "The list's `bosses`: `%{Creature2 id => scale}`."
  @spec bosses(map()) :: %{pos_integer() => float()}
  def bosses(list), do: Map.new(list["bosses"], &{&1["creature_id"], &1["scale"] / 1})

  @doc "The list's `hazards`: `%{Spell4 id => scale}`."
  @spec hazards(map()) :: %{pos_integer() => float()}
  def hazards(list), do: Map.new(list["hazards"], &{&1["spell4_id"], &1["scale"] / 1})

  @doc """
  The list's `attacks`: `%{Creature2 id => %{Spell4 id with the damage row => scale}}`. Those of a place or a boss that is
  held as a whole are left out: all it deals is lowered already.
  """
  @spec attacks(map()) :: %{pos_integer() => %{pos_integer() => float()}}
  def attacks(list) do
    worlds = MapSet.new(list["places"], & &1["world_id"])
    creatures = for b <- list["bosses"], id <- [b["creature_id"] | b["adds"]], into: MapSet.new(), do: id

    for a <- list["attacks"], a["world_id"] not in worlds, a["creature_id"] not in creatures, spell <- a["spells"], reduce: %{} do
      held -> Map.update(held, a["creature_id"], %{spell => a["scale"] / 1}, &Map.put(&1, spell, a["scale"] / 1))
    end
  end
end

defmodule BezgelorWorld.Script.HeldHazards do
  @moduledoc """
  What still hits at the damage scale it had before the dungeons, adventures, expeditions and world bosses went to the
  client's own damage (December 2026): a normal boss at 0.08 (Aethros 0.05, a world boss 0.35), a spell thrown from a unit
  on a player at 0.08 on every difficulty. Their documents say 1.0 now, and this list says where that does not count yet.

  The one list is `held_attacks.json` in `bezgelor_data`'s `priv/data`, one record each; this module reads it when it is
  compiled. Whatever no group has fought and won at the full damage is on it (docs/design/designed-values.md, "Attacks held
  at the old damage scale"). Four kinds of record:

    * `places`: a whole instance. Every damage scale its document names is multiplied by the record's `scale` on normal (a
      creature's `tuning`, a thrown spell's, an enrage's) and by its `veteran` on veteran, where only the scales that both
      difficulties shared were low: a thrown spell's and an enrage's, never the boss's own. `except` names the creatures whose
      document said 1.0 before. A place comes off the list when a played fight shows that a group manages it.
      With it go the vents of Rage Logic, in the walls and in the floor (`place_hazard/2`).
    * `bosses`: one creature on normal, in the same way, with what its script gives its adds (`adds/1`). For the bosses of the open
      world, and for those whose raised health does not fit the full damage.
    * `hazards`: a spell a boss throws from an invisible unit beside or on a player, on every difficulty, wherever an encounter
      throws it: it keeps its scale when its place comes off the list, and the level its document names. (Any other hazard is
      never of a lower level than its boss: a veteran expedition's boss is level 50, and its document names the normal run's
      level alone. `level/3`.)
    * `attacks`: a creature's own cast, swing or script's hit, by creature and spell, on normal: a veteran boss had the full
      damage before. The scale goes by the spell that carries the damage row, so a record names those (`spells`). It counts
      only while neither its place nor its boss is held as a whole.

  An attack is on the last two lists when a player cannot answer it (designed, our own rule): less than 1 s is left from the
  warning to the last moment at which a walk at 7 m/s still ends alive, after 0.2 s of reaction, in the gear a player has
  when they come to the fight and with the shield down. A record says what was reckoned.

  **Where it is done.** A place and a boss are held in the encounter itself, as it is read from its document (`hold/3`,
  `Script.EncounterSpec`): whatever runs it finds the old numbers in it, so its units, its script's hits and a unit that
  copies its stats are held with it, and nothing else in the server knows of the list. A single attack is held where a
  creature's damage is worked out: for a spell's damage row (`Spell.DamageCalculator`, by `Spell.Unit`'s `held_attacks`),
  and for a hit a script deals (`Scripts.BossKit.raw_damage/3`, whose caller names the spell).
  """

  alias BezgelorWorld.Script.HeldHazards.Index

  @path Application.app_dir(:bezgelor_data, "priv/data/held_attacks.json")
  @external_resource @path
  @list @path |> File.read!() |> Jason.decode!()

  @held %{places: Index.places(@list), bosses: Index.bosses(@list), hazards: Index.hazards(@list)}
  @attacks Index.attacks(@list)

  @doc "The places, bosses and thrown spells of the list (`Index`)."
  @spec all() :: %{places: map(), bosses: map(), hazards: map()}
  def all, do: @held

  @doc """
  A parsed encounter (`Script.EncounterSpec.parse_encounter/1`) with the damage scales it keeps, for the creatures it binds
  (`creature_ids`) in a world. `held`: the server's own list (`all/0`), or another one.
  """
  @spec hold(map(), pos_integer() | nil, map()) :: map()
  def hold(spec, world_id, held) do
    {tuning, every} = scales(spec, world_id, held)

    spec
    |> own(tuning)
    |> shared(every)
    |> Map.update!(:abilities, fn abilities -> Enum.map(abilities, &thrown(&1, held.hazards)) end)
  end

  # {the scale on the boss's own damage on normal, the scale on what its document gives every difficulty}
  defp scales(%{creature_ids: ids, difficulty: difficulty}, world_id, %{places: places, bosses: bosses}) do
    case places[world_id] do
      %{normal: normal, veteran: veteran, except: except} ->
        cond do
          Enum.any?(ids, &(&1 in except)) -> {1.0, 1.0}
          difficulty == "normal" -> {normal, normal}
          true -> {normal, veteran || 1.0}
        end

      nil ->
        scale = Enum.find_value(ids, 1.0, &bosses[&1])
        {scale, if(difficulty == "normal", do: scale, else: 1.0)}
    end
  end

  defp own(%{tuning: %{"normal" => %{damage_scale: x} = normal} = tuning} = spec, scale) when is_number(x),
    do: %{spec | tuning: %{tuning | "normal" => %{normal | damage_scale: x * scale}}}

  defp own(spec, _scale), do: spec

  defp shared(spec, scale) when scale == 1.0, do: spec

  defp shared(spec, scale) do
    %{
      spec
      | on_spawn: actions(spec.on_spawn, scale),
        on_aggro: actions(spec.on_aggro, scale),
        on_reset: actions(spec.on_reset, scale),
        on_death: actions(spec.on_death, scale),
        phases: Enum.map(spec.phases, &%{&1 | on_enter: actions(&1.on_enter, scale)}),
        enrage: spec.enrage && %{spec.enrage | actions: actions(spec.enrage.actions, scale)},
        abilities:
          Enum.map(spec.abilities, fn a ->
            %{
              a
              | hazard: hazard(a.hazard, &(&1 * scale)),
                actions: actions(a.actions, scale),
                after_cast: a.after_cast && %{a.after_cast | actions: actions(a.after_cast.actions, scale)}
            }
          end)
    }
  end

  defp actions(list, scale) do
    Enum.map(list, fn
      {:set_damage_scale, who, x} -> {:set_damage_scale, who, x * scale}
      action -> action
    end)
  end

  defp hazard(%{damage_scale: x} = hazard, fun) when is_number(x), do: %{hazard | damage_scale: fun.(x)}
  defp hazard(hazard, _fun), do: hazard

  # A thrown spell on the list never hits harder than its record says, whatever its place does.
  defp thrown(%{hazard: %{}} = ability, hazards) do
    case hazards[ability.spell4_id] || hazards[ability.veteran_spell4_id] do
      nil -> ability
      scale -> %{ability | hazard: hazard(ability.hazard, &min(&1, scale))}
    end
  end

  defp thrown(ability, _hazards), do: ability

  @doc "Is this hazard spell held, at its scale and at its document's level?"
  @spec held?(term()) :: boolean()
  def held?(spell4_id), do: is_map_key(@held.hazards, spell4_id)

  @doc "The level a hazard spell is cast at: its document's if it is held, else no lower than the boss's (nil: unknown)."
  @spec level(term(), pos_integer(), pos_integer() | nil) :: pos_integer()
  def level(spell4_id, document, boss) do
    if boss == nil or held?(spell4_id), do: document, else: max(document, boss)
  end

  @doc "The damage scale a boss's script gives the adds it calls: the held boss's, else the client's own damage (1.0)."
  @spec adds(pos_integer()) :: float()
  def adds(creature_id), do: Map.get(@held.bosses, creature_id, 1.0)

  @doc "The damage scale of what a script of a world deals without a document, at a difficulty (`\"normal\"`, `\"veteran\"`)."
  @spec place(pos_integer(), String.t()) :: float()
  def place(world_id, "normal"), do: get_in(@held.places, [world_id, :normal]) || 1.0
  def place(_world_id, _difficulty), do: 1.0

  @doc """
  The damage scale of a hazard a script of a world deals on both difficulties alike (`"normal"`, `"veteran"`): held on both, as
  the thrown spells of the world's document.
  """
  @spec place_hazard(pos_integer(), String.t()) :: float()
  def place_hazard(world_id, "veteran"), do: get_in(@held.places, [world_id, :veteran]) || 1.0
  def place_hazard(world_id, "normal"), do: place(world_id, "normal")

  @doc "The single attacks a creature holds, by the Spell4 id of the damage row, or nil; `difficulty` 1 is veteran."
  @spec attacks(term(), integer() | nil) :: %{pos_integer() => float()} | nil
  def attacks(creature_id, difficulty) when difficulty in [nil, 0], do: Map.get(@attacks, creature_id)
  def attacks(_creature_id, _difficulty), do: nil
end
