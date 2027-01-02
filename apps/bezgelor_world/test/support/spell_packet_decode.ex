defmodule BezgelorWorld.Test.SpellPacketDecode do
  @moduledoc """
  Reads back the cast packets the server writes (ServerSpellStart, ServerSpellConfirmCast,
  ServerSpellGo, ServerSpellEffectResultAnnounce), for tests that check casts and their results.
  Layouts as the writers in `BezgelorProtocol.Packets.World`.
  """

  alias BezgelorProtocol.PacketReader

  # The damage type of a heal's result (`BezgelorWorld.Spell.DamageCalculator`).
  @heal_damage_type 4
  @unknown_cast %{caster_id: nil, spell4_id: nil}

  @doc """
  ServerSpellStart: `%{server_unique_id, spell4_id, caster_id, primary_target_id, field_position, yaw,
  initial_positions, telegraphs}` (`initial_positions`: `%{unit_id, flags, position, yaw}`).
  """
  def start(bin) do
    r = PacketReader.new(bin)
    {:ok, id, r} = PacketReader.read_uint32(r)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, _unused, r} = PacketReader.read_uint16(r)
    {:ok, primary, r} = PacketReader.read_uint32(r)
    {position, r} = position(r)
    {:ok, yaw, r} = PacketReader.read_float32(r)
    {initial, r} = initial_positions(r)
    {telegraphs, _r} = telegraph_positions(r)

    %{
      server_unique_id: id,
      spell4_id: spell4_id,
      caster_id: caster,
      primary_target_id: primary,
      field_position: position,
      yaw: yaw,
      initial_positions: initial,
      telegraphs: telegraphs
    }
  end

  @doc """
  ServerSpellConfirmCast: `%{client_cast_id, server_unique_id, primary_target_id, position,
  initial_positions, telegraphs}`.
  """
  def confirm(bin) do
    r = PacketReader.new(bin)
    {:ok, client_id, r} = PacketReader.read_uint32(r)
    {:ok, id, r} = PacketReader.read_uint32(r)
    {:ok, primary, r} = PacketReader.read_uint32(r)
    {position, r} = position(r)
    {:ok, _yaw, r} = PacketReader.read_float32(r)
    {initial, r} = initial_positions(r)
    {telegraphs, _r} = telegraph_positions(r)

    %{
      client_cast_id: client_id,
      server_unique_id: id,
      primary_target_id: primary,
      position: position,
      initial_positions: initial,
      telegraphs: telegraphs
    }
  end

  @doc """
  ServerSpellGo: `%{server_unique_id, primary_destination, target_ids, targets, initial_positions,
  telegraphs}` (`targets`: `%{unit_id, flags, effects}` in order; `effects`:
  `%{spell4_effect_id, effect_unique_id, delay_time, time_remaining, damage}`).
  """
  def go(bin) do
    r = PacketReader.new(bin)
    {:ok, id, r} = PacketReader.read_uint32(r)
    {:ok, _ignore_cooldown, r} = PacketReader.read_bits(r, 1)
    {destination, r} = position(r)
    {:ok, count, r} = PacketReader.read_bits(r, 8)

    {targets, r} =
      Enum.reduce(List.duplicate(nil, count), {[], r}, fn _, {acc, r} ->
        {target, r} = target_info(r)
        {acc ++ [target], r}
      end)

    {initial, r} = initial_positions(r)
    {telegraphs, r} = telegraph_positions(r)
    {:ok, count, r} = PacketReader.read_bits(r, 8)
    {missiles, _r} = Enum.map_reduce(List.duplicate(nil, count), r, fn _, reader -> missile_info(reader) end)

    %{
      server_unique_id: id,
      missiles: missiles,
      primary_destination: destination,
      target_ids: Enum.map(targets, & &1.unit_id),
      targets: targets,
      initial_positions: initial,
      telegraphs: telegraphs
    }
  end

  defp missile_info(r) do
    {from, r} = position(r)
    {:ok, travel_ms, r} = PacketReader.read_uint32(r)
    {:ok, target, r} = PacketReader.read_uint32(r)
    {to, r} = position(r)
    {:ok, _hit, r} = PacketReader.read_bits(r, 1)
    {%{from: from, to: to, target_id: target, travel_ms: travel_ms}, r}
  end

  @doc "ServerSpellEffectResultAnnounce with its cast, effect, target and damage results."
  def effect_result_announce(bin) do
    r = PacketReader.new(bin)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, effect_id, r} = PacketReader.read_bits(r, 19)
    {:ok, target_id, r} = PacketReader.read_uint32(r)
    {:ok, count, r} = PacketReader.read_bits(r, 8)
    {results, _r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, reader -> effect_result(reader) end)

    %{
      server_unique_id: cast_id,
      spell4_effect_id: effect_id,
      target_id: target_id,
      results: results
    }
  end

  @doc """
  ServerEntityCreate of a unit spawned through the creature pipeline (a NonPlayer-model entity
  type): `%{guid, entity_type, creature_id, create_flags}`.
  """
  def entity_create(bin) do
    r = PacketReader.new(bin)
    {:ok, guid, r} = PacketReader.read_uint32(r)
    {:ok, entity_type, r} = PacketReader.read_bits(r, 6)
    {:ok, creature_id, r} = PacketReader.read_bits(r, 18)
    {:ok, _checklist_idx, r} = PacketReader.read_bits(r, 8)
    {:ok, create_flags, _r} = PacketReader.read_bits(r, 8)
    %{guid: guid, entity_type: entity_type, creature_id: creature_id, create_flags: create_flags}
  end

  @doc """
  ServerEntityCommand: `%{guid, commands}`, the commands in order as `{:set_rotation, yaw}`,
  `{:face_unit, unit_id}`, `{:set_position, position}` or the command id of any other (the reading
  stops at the first command it does not know the size of). With `blend: true` a face-unit
  command keeps its blend bit, `{:face_unit, unit_id, blend}` (0 or 1), and the map has the
  header's command `count`.
  """
  def entity_command(bin, opts \\ []) do
    blend? = Keyword.get(opts, :blend, false)
    r = PacketReader.new(bin)
    {:ok, guid, r} = PacketReader.read_uint32(r)
    {:ok, _time, r} = PacketReader.read_uint32(r)
    {:ok, _reset, r} = PacketReader.read_bits(r, 1)
    {:ok, _server_controlled, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_bits(r, 5)
    commands = commands(r, count, blend?)

    if blend?,
      do: %{guid: guid, count: count, commands: commands},
      else: %{guid: guid, commands: commands}
  end

  defp commands(_r, 0, _blend?), do: []

  defp commands(r, n, blend?) do
    {:ok, id, r} = PacketReader.read_bits(r, 5)

    case id do
      14 ->
        {{yaw, _, _}, r} = position(r)
        {:ok, _blend, r} = PacketReader.read_bits(r, 1)
        [{:set_rotation, yaw} | commands(r, n - 1, blend?)]

      18 ->
        {:ok, unit, r} = PacketReader.read_uint32(r)
        {:ok, blend, r} = PacketReader.read_bits(r, 1)
        face = if blend?, do: {:face_unit, unit, blend}, else: {:face_unit, unit}
        [face | commands(r, n - 1, blend?)]

      2 ->
        {at, r} = position(r)
        {:ok, _blend, r} = PacketReader.read_bits(r, 1)
        [{:set_position, at} | commands(r, n - 1, blend?)]

      # SetState: its flags. (A creature that walks above the ground is stopped with it, `CreatureMovement.stop_commands/2`.)
      24 ->
        {:ok, state, r} = PacketReader.read_bits(r, 32)
        [{:set_state, state} | commands(r, n - 1, blend?)]

      id when id in [13, 26, 10, 29, 21] ->
        {:ok, _flag, r} = PacketReader.read_bits(r, 1)
        [id | commands(r, n - 1, blend?)]

      other ->
        [other]
    end
  end

  @doc "ServerSpellList: `[%{caster_id, target_id, server_unique_id, spell4_id, targets}]`."
  def spell_list(bin) do
    {:ok, count, r} = PacketReader.read_uint32(PacketReader.new(bin))

    {casts, _r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, caster, r} = PacketReader.read_uint32(r)
        {:ok, target, r} = PacketReader.read_uint32(r)
        {:ok, id, r} = PacketReader.read_uint32(r)
        {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
        {:ok, _casting, r} = PacketReader.read_bits(r, 1)
        {:ok, targets, r} = PacketReader.read_uint32(r)

        {targets, r} =
          Enum.map_reduce(List.duplicate(nil, targets), r, fn _, r -> target_info(r) end)

        {_initial, r} = initial_positions(r)
        {_telegraphs, r} = telegraph_positions(r)

        cast = %{
          caster_id: caster,
          target_id: target,
          server_unique_id: id,
          spell4_id: spell4_id,
          targets: targets
        }

        {cast, r}
      end)

    casts
  end

  defp target_info(r) do
    {:ok, unit_id, r} = PacketReader.read_uint32(r)
    {:ok, _ndx, r} = PacketReader.read_bits(r, 8)
    {:ok, flags, r} = PacketReader.read_bits(r, 8)
    {:ok, _instances, r} = PacketReader.read_bits(r, 16)
    {:ok, _result, r} = PacketReader.read_bits(r, 4)
    {:ok, count, r} = PacketReader.read_bits(r, 8)

    {effects, r} =
      Enum.reduce(List.duplicate(nil, count), {[], r}, fn _, {acc, r} ->
        {effect, r} = effect_info(r)
        {acc ++ [effect], r}
      end)

    {%{unit_id: unit_id, flags: flags, effects: effects}, r}
  end

  defp effect_info(r) do
    {:ok, effect_id, r} = PacketReader.read_bits(r, 19)
    {:ok, unique, r} = PacketReader.read_uint32(r)
    {:ok, delay, r} = PacketReader.read_uint32(r)
    {:ok, remaining, r} = PacketReader.read_uint32(r)
    {:ok, kind, r} = PacketReader.read_bits(r, 2)

    effect = %{
      spell4_effect_id: effect_id,
      effect_unique_id: unique,
      delay_time: delay,
      time_remaining: if(remaining >= 0x8000_0000, do: remaining - 0x1_0000_0000, else: remaining)
    }

    if kind == 1 do
      {damage, r} = effect_result(r)

      amounts =
        Map.merge(go_amounts(damage), %{
          killed: damage.killed,
          combat_result: damage.combat_result
        })

      additional =
        Enum.map(damage.additional_results, &Map.merge(go_amounts(&1), Map.take(&1, [:overheal, :glance])))
      {Map.merge(effect, %{damage: amounts, additional: additional}), r}
    else
      {:ok, _, r} = PacketReader.read_bits(r, 1)
      {Map.put(effect, :damage, nil), r}
    end
  end

  defp effect_result(r) do
    {amounts, r} = damage_amounts(r)
    {:ok, killed, r} = PacketReader.read_bits(r, 1)
    {:ok, result, r} = PacketReader.read_bits(r, 4)
    {:ok, type, r} = PacketReader.read_bits(r, 3)
    {:ok, count, r} = PacketReader.read_bits(r, 8)

    {additional, r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, reader ->
        {amounts, reader} = additional_amounts(reader)
        {:ok, _result, reader} = PacketReader.read_bits(reader, 3)
        {amounts, reader}
      end)

    {Map.merge(amounts, %{
       killed: killed == 1,
       combat_result: result,
       damage_type: type,
       additional_results: additional
     }), r}
  end

  defp damage_amounts(r) do
    fields = [
      :raw_damage,
      :raw_scaled_damage,
      :absorbed_amount,
      :shield_absorb_amount,
      :adjusted_damage,
      :overkill_amount,
      :glance
    ]

    {values, r} =
      Enum.map_reduce(fields, r, fn _, reader ->
        {:ok, value, reader} = PacketReader.read_uint32(reader)
        {value, reader}
      end)

    {Map.new(Enum.zip(fields, values)), r}
  end

  # A Multi-Hit's additional result (AdditionalEffectResult) has the client's own order: raw,
  # amount (landed), overheal, absorption, shield, glance or absorb, overkill.
  defp additional_amounts(r) do
    fields = [
      :raw_damage,
      :adjusted_damage,
      :overheal,
      :absorbed_amount,
      :shield_absorb_amount,
      :glance,
      :overkill_amount
    ]

    {values, r} =
      Enum.map_reduce(fields, r, fn _, reader ->
        {:ok, value, reader} = PacketReader.read_uint32(reader)
        {value, reader}
      end)

    {Map.new(Enum.zip(fields, values)), r}
  end

  defp go_amounts(damage) do
    %{
      raw: damage.raw_damage,
      absorbed: damage.absorbed_amount,
      shield: damage.shield_absorb_amount,
      adjusted: damage.adjusted_damage,
      overkill: damage.overkill_amount
    }
  end

  @doc """
  The hits a client was shown in `packets`, as `{caster, target, spell4, amount}` (amount: landed plus
  absorbed plus shield): each ServerSpellGo damage result, its caster and spell from the cast's
  ServerSpellStart (a Multi-Hit's extra hit is in the effect's `additional`). A hit settled at its
  impact is not in the Go: `announced_hits/2` has it.

  A player's own press has no ServerSpellStart (its caster is sent a ServerSpellConfirmCast instead): pass
  `{caster, spell4}` as `own` to name the cast that a ServerSpellConfirmCast in `packets` opened.
  """
  def go_hits(packets, own \\ nil) do
    casts = casts_by_id(packets, own)

    for {:server_spell_go, bin} <- packets,
        go = go(bin),
        %{caster_id: caster, spell4_id: spell4} <- [Map.get(casts, go.server_unique_id, @unknown_cast)],
        t <- go.targets,
        %{damage: %{adjusted: adjusted, absorbed: absorbed, shield: shield}} <- t.effects,
        do: {caster, t.unit_id, spell4, adjusted + absorbed + shield}
  end

  @doc """
  The hits a client was shown after their cast went off, as `go_hits/2`: each damage result of a
  ServerSpellEffectResultAnnounce (a hit settled at its impact, or a damage tick). Heals are left out.
  """
  def announced_hits(packets, own \\ nil) do
    casts = casts_by_id(packets, own)

    for {:server_spell_effect_result_announce, bin} <- packets,
        announce = effect_result_announce(bin),
        %{caster_id: caster, spell4_id: spell4} <- [Map.get(casts, announce.server_unique_id, @unknown_cast)],
        r <- announce.results,
        r.damage_type != @heal_damage_type,
        do: {caster, announce.target_id, spell4, r.adjusted_damage + r.absorbed_amount + r.shield_absorb_amount}
  end

  # The casts opened in `packets` by their id: ServerSpellStart, and with `own` the ServerSpellConfirmCast.
  defp casts_by_id(packets, own) do
    casts = for {:server_spell_start, bin} <- packets, s = start(bin), into: %{}, do: {s.server_unique_id, s}

    confirmed =
      case own do
        {caster, spell4} ->
          for {:server_spell_confirm_cast, bin} <- packets,
              into: %{},
              do: {confirm(bin).server_unique_id, %{caster_id: caster, spell4_id: spell4}}

        nil ->
          %{}
      end

    Map.merge(confirmed, casts)
  end

  defp initial_positions(r) do
    {:ok, count, r} = PacketReader.read_bits(r, 8)

    Enum.reduce(List.duplicate(nil, count), {[], r}, fn _, {acc, r} ->
      {:ok, unit, r} = PacketReader.read_uint32(r)
      {:ok, flags, r} = PacketReader.read_bits(r, 8)
      {position, r} = position(r)
      {:ok, yaw, r} = PacketReader.read_float32(r)
      {:ok, _pitch, r} = PacketReader.read_float32(r)
      {acc ++ [%{unit_id: unit, flags: flags, position: position, yaw: yaw}], r}
    end)
  end

  defp telegraph_positions(r) do
    {:ok, count, r} = PacketReader.read_bits(r, 8)

    Enum.reduce(List.duplicate(nil, count), {[], r}, fn _, {acc, r} ->
      {:ok, telegraph, r} = PacketReader.read_uint16(r)
      {:ok, attached, r} = PacketReader.read_uint32(r)
      {:ok, _flags, r} = PacketReader.read_bits(r, 8)
      {position, r} = position(r)
      {:ok, yaw, r} = PacketReader.read_float32(r)
      {:ok, _pitch, r} = PacketReader.read_float32(r)

      {acc ++
         [%{telegraph_id: telegraph, attached_unit_id: attached, position: position, yaw: yaw}],
       r}
    end)
  end

  defp position(r) do
    {:ok, x, r} = PacketReader.read_float32(r)
    {:ok, y, r} = PacketReader.read_float32(r)
    {:ok, z, r} = PacketReader.read_float32(r)
    {{x, y, z}, r}
  end
end
