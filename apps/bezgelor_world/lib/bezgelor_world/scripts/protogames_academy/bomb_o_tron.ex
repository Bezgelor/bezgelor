defmodule BezgelorWorld.Scripts.ProtogamesAcademy.BombOTron do
  @moduledoc """
  Seek-N-Slaughter's Bomb-O-Tron (Creature2 67724 / 71204): the `bomb-o-tron` kit of `protogames-academy.json`.

    * **Normal**: the kit alone, the 20 s Explosion cast (76342).
    * **Veteran**: Short Fuse (81663, "Unstable compound that explodes when destroyed."). Its damage row takes 3.3% of
      the bomb's own maximum health every second (`parameterType` 8, `parameterValue` 0.033, `tickTime` 1000), so a bomb
      nobody touches lasts 31 s; whenever it is destroyed, by the group or by its fuse, it goes off: the map script has
      a unit cast the veteran Explosion (81665, which has no cast time) where it stood. One that still stands 18 s after
      it appeared (the `delayTime` of effect 216662, the row the text of Bomb-O-Tron Blitz names) loses that challenge
      (4933). A wipe and the boss's death take the bombs away with no blast.

  Signals to the map script: `bomb_destroyed` (`guid`, `position`, `level`), `bomb_too_old`.
  """
  use BezgelorWorld.Script.Encounter

  alias BezgelorWorld.Script.{Context, Encounter}

  @burn_ms 1_000
  @burn_share 0.033
  @blitz_ms 18_000

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      if veteran?(ctx),
        do:
          {[{:timer, :burn, @burn_ms}],
           Map.merge(state(ctx), %{lit_at: now(ctx), too_old: false})},
        else: []
    end)
  end

  @impl true
  def on_timer(:burn, _data, ctx) do
    state = state(ctx)

    case Context.owner(ctx) do
      %{alive?: true, health: health, max_health: max} ->
        too_old? = not state.too_old and now(ctx) - state.lit_at >= @blitz_ms
        told = if too_old?, do: [{:signal, :map, "bomb_too_old", nil}], else: []
        left = health - max(ceil(max * @burn_share), 1)
        # (its health is set, not hurt by someone: the fuse gives nobody threat)
        burn =
          if left > 0,
            do: [{:set_health, :self, left}, {:timer, :burn, @burn_ms}],
            else: [{:kill, :self}]

        {told ++ burn, %{state | too_old: state.too_old or too_old?}}

      _ ->
        :ok
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # (a reset ends its timers; the fuse burns on)
  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      if veteran?(ctx), do: [{:timer, :burn, @burn_ms}], else: []
    end)
  end

  # (the blast before the kit's own `on_death`, which removes the bomb)
  @impl true
  def on_death(killer, ctx) do
    blast =
      case Context.owner(ctx) do
        %{guid: guid, position: position, level: level} ->
          if veteran?(ctx),
            do: [
              {:signal, :map, "bomb_destroyed", %{guid: guid, position: position, level: level}}
            ],
            else: []

        _ ->
          []
      end

    case super(killer, ctx) do
      {actions, state} -> {blast ++ actions, state}
      other -> other
    end
  end

  defp veteran?(ctx), do: Encounter.difficulty(ctx) == "veteran"
end
