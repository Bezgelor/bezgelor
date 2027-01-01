defmodule BezgelorWorld.Hazard.Meter do
  @moduledoc """
  The zone side of an environmental hazard's meter (`BezgelorWorld.Hazard.step/4`), for the scripts that say who is
  exposed to it: the Everstar Grove's Radioactive Pools (`Scripts.EverstarRadioactivePools`) and the Radiation Spills
  of Coldwater Gulch (`Scripts.RadiationSpills`).

  Once a second (`pulse/5`) each live player who is exposed or has a meter is stepped:

    * the client is shown the hazard, its changes and its end (`Hazard.packets/5`);
    * a threshold's spell is put on the player and taken off when the meter leaves it, for the status they see;
    * the spell's damage, a fraction of the maximum health, is dealt once a second while the player is exposed. Outside
      the meter empties and nothing hurts: our choice, as the client's Damage rows run for as long as the poison is
      held, and it is held until the meter is under its threshold; who steps back in goes on from where it stands.

  A player who dies loses the meter. Logs `[Hazard]`.
  """

  require Logger

  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Script.Context

  @doc """
  One second of `entry` (`Hazard.entry/1`) for the map's players: `meters` is `guid => meter`, `exposed?` says of a
  player (`Script.Context.players/1`) whether they stand in the hazard, `what` names it in the log. Returns the
  meters and the script actions.
  """
  @spec pulse(
          map(),
          %{integer() => Hazard.meter()},
          (map() -> boolean()),
          String.t(),
          Context.t()
        ) ::
          {%{integer() => Hazard.meter()}, [tuple()]}
  def pulse(entry, meters, exposed?, what, ctx) do
    players = Map.new(Context.players(ctx), &{&1.guid, &1})

    # A player who left the map takes nothing with them: their client forgets the hazard.
    meters = Map.take(meters, Map.keys(players))

    Enum.reduce(players, {meters, []}, fn {guid, p}, {meters, acc} ->
      {meter, out} = player(entry, Map.get(meters, guid), p, exposed?.(p), what)
      meters = if meter, do: Map.put(meters, guid, meter), else: Map.delete(meters, guid)
      {meters, acc ++ out}
    end)
  end

  defp player(entry, meter, %{alive?: false} = p, _exposed?, _what) do
    if meter,
      do:
        {nil,
         script_actions(entry, nil, [{:end_spell, Hazard.spell(entry, meter.tier)}, :remove], p)},
      else: {nil, []}
  end

  defp player(entry, meter, p, exposed?, what) do
    {next, actions} = Hazard.step(entry, meter, exposed?)

    actions =
      if exposed?,
        do: actions,
        else: Enum.reject(actions, &match?({:damage, _}, &1))

    if :enable in actions, do: Logger.info("[Hazard] #{p.name} walks into a #{what}")

    {next, script_actions(entry, next, actions, p)}
  end

  defp script_actions(entry, meter, actions, p) do
    Enum.flat_map(actions, fn
      action when action in [:enable, :update] ->
        Hazard.packets(p.guid, entry, meter.value, action, meter.tier)

      :remove ->
        Hazard.packets(p.guid, entry, 0, :remove)

      {:start_spell, spell} ->
        [{:apply_aura, p.guid, spell}]

      {:end_spell, nil} ->
        []

      {:end_spell, spell} ->
        [{:remove_aura, p.guid, spell}]

      {:damage, fraction} ->
        case round((p.max_health || 0) * fraction) do
          n when n > 0 -> [{:hurt, p.guid, n, nil}]
          _ -> []
        end
    end)
  end
end
