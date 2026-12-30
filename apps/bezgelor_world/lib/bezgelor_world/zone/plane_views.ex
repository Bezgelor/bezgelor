defmodule BezgelorWorld.Zone.PlaneViews do
  @moduledoc """
  What a client is sent of a unit that comes back into its view with a change of planes (`BezgelorWorld.Planes`): Void
  Slip took it away for a few seconds, and the client dropped all it knew of it.

    * `spell_inits/3` - the lasting effects on the unit, for the SpellInit list of its ServerEntityCreate, each with the
      time it has left: the icons and visuals the client had from the casts that put them on;
    * `open_starts/1` - the casts the unit has begun and that have not gone off, as the ServerSpellStart each began with,
      so its cast bar and telegraph are there again. The message has no field for the time already gone: the client draws
      them from their beginning, and the hit comes when it is due;
    * `closed_casts/1` - the ServerSpellFinish of the same casts, for a client that loses the unit: the client drops a
      spell only when it is told to, so its telegraph would stay on the ground. That of a field a creature has laid
      (`Spell.GroundField`) as well: it no longer takes in who lost sight of it, also once they are back. And that of a
      cast it holds on (`Spell.Caster` `held_view/1`): who gets its creature back is sent the start and the Go again
      with it (`BezgelorProtocol.CreatureView`), so those are not among `open_starts/1`.

  A unit that comes into view by distance is sent none of this, as before.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerSpellFinish, ServerSpellStart}

  @caster_flag 0x1
  @primary_flag 0x2

  @doc "The SpellInit entries for the auras on unit `guid`, one for each cast that put some on it."
  @spec spell_inits(map() | nil, non_neg_integer(), integer()) :: [map()]
  def spell_inits(auras, guid, now) do
    listed =
      for {_id, %{cast_id: cast, effect_id: row} = aura} <- auras || %{},
          is_integer(cast) and cast > 0 and is_integer(row) and row > 0,
          left = time_left(aura, now),
          left != 0,
          do: {aura, left}

    listed
    |> Enum.group_by(fn {aura, _left} -> {aura.cast_id, aura.spell4_id, aura.caster_guid} end)
    |> Enum.sort()
    |> Enum.map(fn {{cast, spell4_id, caster}, auras} ->
      %{
        caster_id: caster || 0,
        target_id: guid,
        server_unique_id: cast,
        spell4_id: spell4_id,
        targets: [
          %{
            unit_id: guid,
            target_flags: if(caster == guid, do: @caster_flag, else: @primary_flag),
            instance_count:
              auras |> Enum.map(fn {aura, _} -> Map.get(aura, :stacks) || 1 end) |> Enum.max(),
            effects:
              for {aura, left} <- auras do
                %{
                  spell4_effect_id: aura.effect_id,
                  effect_unique_id: aura.effect_unique_id,
                  time_remaining: left
                }
              end
          }
        ]
      }
    end)
  end

  # -1: until it is taken off, as in ServerSpellGo.
  defp time_left(aura, now) do
    case Map.get(aura, :expires_at) do
      at when is_integer(at) -> max(at - now, 0)
      _ -> -1
    end
  end

  @doc "The starts of the casts of `caster` (`Spell.Caster`) that have not gone off yet, `[{opcode, data}]`."
  @spec open_starts(map() | nil) :: [{atom(), binary()}]
  def open_starts(caster), do: for({_id, start} <- open(caster), do: encode(start))

  @doc "What ends those casts for a client that loses their caster, `[{opcode, data}]`."
  @spec closed_casts(map() | nil) :: [{atom(), binary()}]
  def closed_casts(caster) do
    ids = Enum.map(open(caster), &elem(&1, 0)) ++ held(caster) ++ laid(caster)
    for id <- ids, do: encode(%ServerSpellFinish{server_unique_id: id})
  end

  # The casts it holds on, whether they have gone off or not.
  defp held(%{pending: pending}), do: for({id, %{shown: [_ | _]}} <- pending, do: id)
  defp held(_caster), do: []

  # The fields that take in only who is still shown them (`shown`, `Spell.Caster` `stand_field/10`). One that takes in
  # whoever is there (`:all`) stays drawn, since it hurts again who comes back.
  defp laid(%{finishing: finishing}), do: for({id, %{standing: %{shown: %MapSet{}}}} <- finishing, do: id)
  defp laid(_caster), do: []

  defp open(%{pending: pending}) when map_size(pending) > 0 do
    for {id, %{begun: %ServerSpellStart{} = start} = cast} <- pending,
        not Map.get(cast, :went, false),
        do: {id, start}
  end

  defp open(_caster), do: []

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end
end
