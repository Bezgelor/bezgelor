defmodule BezgelorWorld.Instances.Directory do
  @moduledoc """
  The realm's instanced-map state, pure (F4): which instances exist, who owns
  them, who is in them, map locks (bindings) and pending removals. Kept by
  `BezgelorWorld.Instances.Manager`; every transition here is a function of the
  state and its arguments, so it can be unit-tested.

  Ported from NexusForever `InstancedMap` / `ContentInstancedMap` and `MapLock*`
  and completed where NF has TODOs:

  - **Map locks (bindings).** NF keeps a solo lock per character and world, a
    match lock, and a residence lock; its group lock is a TODO. Here a binding
    is `{owner, world_id, difficulty} -> instance_id`, the owner being the
    player's group (`{:group, group_id}`) or the player (`{:solo,
    character_id}`), so a group shares one instance and a player outside a group
    gets their own. A binding lasts while its instance does (it ends when the
    instance unloads or is reset).
  - **Lockouts** (persisted, `BezgelorDb.Instances`): a character saved to an
    instance may only enter that instance until the reset; the Manager passes
    the character's lockout in, and the instance is created again with the same
    id (and its defeated encounters) if it had unloaded.
  - **Occupancy.** Players in an instance, plus reservations for players
    loading into it, keep it alive; an instance with neither unloads after
    `Rules.empty_unload_ms/0` (NF `MapInstance` unload timer).
  - **Creation limit** per character per hour (NF `MapManager` MaxInstances).
  - **Pending removal**: a player in a group's instance who is no longer in
    that group is removed after a countdown (NF `EnqueuePendingRemoval`,
    reason GroupMembership), unless they rejoin first.
  """

  @type key :: {non_neg_integer(), non_neg_integer()}
  @type owner :: {:group, non_neg_integer()} | {:solo, non_neg_integer()}

  @type instance :: %{
          key: key(),
          world_id: non_neg_integer(),
          instance_id: non_neg_integer(),
          kind: atom(),
          owner: owner(),
          difficulty: 0 | 1,
          prime_level: non_neg_integer(),
          rally: boolean(),
          max_players: pos_integer(),
          lockout: :none | :daily | :weekly,
          created_at: integer(),
          occupants: %{non_neg_integer() => pid()},
          reserved: %{non_neg_integer() => integer()},
          empty_since: integer() | nil,
          defeated: [String.t()]
        }

  defstruct instances: %{},
            bindings: %{},
            next_id: 2,
            creations: %{},
            removals: %{}

  @type t :: %__MODULE__{
          instances: %{key() => instance()},
          bindings: %{{owner(), non_neg_integer(), 0 | 1} => non_neg_integer()},
          next_id: pos_integer(),
          creations: %{non_neg_integer() => [integer()]},
          removals: %{non_neg_integer() => %{key: key(), deadline: integer()}}
        }

  @doc "An empty directory whose instance numbers start above `max_saved_id`."
  @spec new(non_neg_integer()) :: t()
  def new(max_saved_id \\ 0), do: %__MODULE__{next_id: max(max_saved_id + 1, 2)}

  @doc "The owner a player's entry is keyed by: its group, or itself."
  @spec owner(non_neg_integer(), non_neg_integer() | nil) :: owner()
  def owner(_character_id, group_id) when is_integer(group_id), do: {:group, group_id}
  def owner(character_id, _), do: {:solo, character_id}

  @doc """
  Where a player entering `req.world_id` goes. `req`: `character_id`,
  `group_id`, `world_id`, `kind`, `difficulty`, `prime_level`, `rally`,
  `max_players`, `lockout` (period), optional `instance_id` (a GM sending the
  player into a given instance) and `saved` (the character's unexpired lockout
  for this world and difficulty: `%{instance_id, encounters}`, or nil).

  Returns `{:ok, key, :joined | :created, dir}` (the player is reserved a
  place) or `{:error, reason}` with `reason` one of `:instance_not_found`,
  `:different_saved_instance`, `:full`, `:limit_exceeded`.
  """
  @spec resolve(t(), map(), integer()) :: {:ok, key(), :joined | :created, t()} | {:error, atom()}
  def resolve(dir, %{instance_id: id} = req, now) when is_integer(id) do
    key = {req.world_id, id}

    case dir.instances[key] do
      nil -> {:error, :instance_not_found}
      # A GM sends a player in regardless of the group size.
      _instance -> {:ok, key, :joined, reserve(dir, key, req.character_id, now)}
    end
  end

  def resolve(dir, req, now) do
    # A residence or a match keys its instance by its own owner (`{:residence, id}`,
    # `{:match, id}`: housing and matching, later); content by group or player.
    owner = req[:owner] || owner(req.character_id, req[:group_id])
    binding = {owner, req.world_id, req.difficulty}
    # `fresh` (the group finder): a new instance for this run even if the owner
    # still has one of the world running; the binding moves to the new one.
    fresh? = Map.get(req, :fresh, false)
    bound = if fresh? or over?(dir, {req.world_id, dir.bindings[binding]}), do: nil, else: dir.bindings[binding]
    saved = if fresh?, do: nil, else: req[:saved]

    cond do
      # Saved to one instance but the group is in another (NF
      # InstanceDifferentSavedInstance).
      saved && bound && bound != saved.instance_id && alive?(dir, {req.world_id, bound}) ->
        {:error, :different_saved_instance}

      saved ->
        enter_or_create(dir, req, owner, binding, saved.instance_id, saved.encounters, now)

      bound && alive?(dir, {req.world_id, bound}) ->
        join(dir, {req.world_id, bound}, req.character_id, now)

      # (`defeated`: a tester's new instance with its first bosses left out, `Instances.BossStart`)
      true ->
        create(dir, req, owner, binding, nil, Map.get(req, :defeated) || [], now)
    end
  end

  # A run that has ended (`finished/2`) and that nobody is in: the next one in begins a new one.
  defp over?(dir, key) do
    case dir.instances[key] do
      %{finished: true, occupants: occupants, reserved: reserved} -> occupants == %{} and reserved == %{}
      _ -> false
    end
  end

  defp enter_or_create(dir, req, owner, binding, id, encounters, now) do
    if alive?(dir, {req.world_id, id}) do
      dir = put_in(dir.bindings[binding], id)
      join(dir, {req.world_id, id}, req.character_id, now)
    else
      create(dir, req, owner, binding, id, encounters, now)
    end
  end

  defp join(dir, key, character_id, now) do
    instance = dir.instances[key]
    inside = Map.merge(instance.occupants, instance.reserved)

    if map_size(inside) >= instance.max_players and not Map.has_key?(inside, character_id),
      do: {:error, :full},
      else: {:ok, key, :joined, reserve(dir, key, character_id, now)}
  end

  defp create(dir, req, owner, binding, saved_id, encounters, now) do
    {limit, window} = req[:creation_limit] || {10, 3_600_000}
    recent = Enum.filter(Map.get(dir.creations, req.character_id, []), &(now - &1 < window))

    if length(recent) >= limit and not Map.get(req, :bypass_limit, false) do
      {:error, :limit_exceeded}
    else
      {id, dir} =
        case saved_id do
          nil -> {dir.next_id, %{dir | next_id: dir.next_id + 1}}
          id -> {id, %{dir | next_id: max(dir.next_id, id + 1)}}
        end

      key = {req.world_id, id}

      instance = %{
        key: key,
        world_id: req.world_id,
        instance_id: id,
        kind: req.kind,
        owner: owner,
        difficulty: req.difficulty,
        prime_level: req[:prime_level] || 0,
        rally: req[:rally] || false,
        # (nil: the world's own level, `Instances.Rules.party_levels/1`)
        level: req[:level],
        max_players: req.max_players,
        lockout: req[:lockout] || :none,
        created_at: now,
        occupants: %{},
        reserved: %{},
        empty_since: nil,
        defeated: encounters
      }

      dir = %{
        dir
        | instances: Map.put(dir.instances, key, instance),
          bindings: Map.put(dir.bindings, binding, id),
          # (a house is no run: it starts anew whenever somebody comes home to it, from an expedition of its plot too)
          creations: Map.put(dir.creations, req.character_id, if(req[:kind] == :residence, do: recent, else: [now | recent]))
      }

      {:ok, key, :created, reserve(dir, key, req.character_id, now)}
    end
  end

  defp reserve(dir, key, character_id, now) do
    update_in(dir.instances[key], fn i ->
      %{i | reserved: Map.put(i.reserved, character_id, now), empty_since: nil}
    end)
  end

  @doc "Is the instance known (running or about to run)?"
  @spec alive?(t(), key()) :: boolean()
  def alive?(dir, key), do: Map.has_key?(dir.instances, key)

  @doc "A player is now in the instance (world entry); its reservation becomes occupancy."
  @spec entered(t(), key(), non_neg_integer(), pid()) :: t()
  def entered(dir, key, character_id, pid) do
    case dir.instances[key] do
      nil ->
        dir

      instance ->
        instance = %{
          instance
          | occupants: Map.put(instance.occupants, character_id, pid),
            reserved: Map.delete(instance.reserved, character_id),
            empty_since: nil
        }

        put_in(dir.instances[key], instance)
    end
  end

  @doc "A player left the instance (or its reservation lapsed); an empty instance starts its unload clock."
  @spec left(t(), key(), non_neg_integer(), integer()) :: t()
  def left(dir, key, character_id, now) do
    dir = %{dir | removals: drop_removal(dir.removals, character_id, key)}

    case dir.instances[key] do
      nil ->
        dir

      instance ->
        instance = %{
          instance
          | occupants: Map.delete(instance.occupants, character_id),
            reserved: Map.delete(instance.reserved, character_id)
        }

        put_in(dir.instances[key], mark_empty(instance, now))
    end
  end

  defp drop_removal(removals, character_id, key) do
    case removals[character_id] do
      %{key: ^key} -> Map.delete(removals, character_id)
      _ -> removals
    end
  end

  defp mark_empty(instance, now) do
    if instance.occupants == %{} and instance.reserved == %{} and is_nil(instance.empty_since),
      do: %{instance | empty_since: now},
      else: instance
  end

  @doc "Drop reservations older than `max_age_ms` (a client that never finished loading)."
  @spec expire_reservations(t(), integer(), pos_integer()) :: t()
  def expire_reservations(dir, now, max_age_ms) do
    instances =
      Map.new(dir.instances, fn {key, i} ->
        reserved = for {cid, at} <- i.reserved, now - at < max_age_ms, into: %{}, do: {cid, at}
        {key, mark_empty(%{i | reserved: reserved}, now)}
      end)

    %{dir | instances: instances}
  end

  @doc "Instances empty for at least `unload_ms`."
  @spec due_unloads(t(), integer(), pos_integer()) :: [key()]
  def due_unloads(dir, now, unload_ms) do
    for {key, %{empty_since: at}} <- dir.instances, is_integer(at), now - at >= unload_ms, do: key
  end

  @doc "The instance is gone: forget it and every binding to it."
  @spec unloaded(t(), key()) :: t()
  def unloaded(dir, {world_id, id} = key) do
    bindings = for {b, bid} <- dir.bindings, not (elem(b, 1) == world_id and bid == id), into: %{}, do: {b, bid}
    removals = for {cid, r} <- dir.removals, r.key != key, into: %{}, do: {cid, r}
    %{dir | instances: Map.delete(dir.instances, key), bindings: bindings, removals: removals}
  end

  @doc "An encounter was defeated in the instance (saved progress)."
  @spec defeated(t(), key(), String.t()) :: t()
  def defeated(dir, key, encounter) do
    case dir.instances[key] do
      nil -> dir
      i -> put_in(dir.instances[key], %{i | defeated: Enum.uniq(i.defeated ++ [encounter])})
    end
  end

  @doc "The instance's run has ended: once it is empty, its owner's next entry makes a new instance."
  @spec finished(t(), key()) :: t()
  def finished(dir, key) do
    case dir.instances[key] do
      nil -> dir
      i -> put_in(dir.instances[key], Map.put(i, :finished, true))
    end
  end

  @doc """
  Reset `owner`'s instances (`scope` `:all` or one world id): every bound
  instance nobody is in or loading into is forgotten (to be stopped), the
  others are reported in use. Returns `{[{world_id, :reset | :in_use}], keys
  to stop, dir}`. A character's lockouts are not touched: a saved character
  still goes back to its saved instance.
  """
  @spec reset(t(), owner(), :all | non_neg_integer()) :: {[{non_neg_integer(), :reset | :in_use}], [key()], t()}
  def reset(dir, owner, scope) do
    bound =
      for {{^owner, world_id, _difficulty}, id} <- dir.bindings,
          scope == :all or scope == world_id,
          do: {world_id, id}

    Enum.reduce(bound, {[], [], dir}, fn {world_id, _id} = key, {results, stop, dir} ->
      case dir.instances[key] do
        %{occupants: o, reserved: r} when map_size(o) > 0 or map_size(r) > 0 ->
          {[{world_id, :in_use} | results], stop, dir}

        nil ->
          {[{world_id, :reset} | results], stop, unloaded(dir, key)}

        _ ->
          {[{world_id, :reset} | results], [key | stop], unloaded(dir, key)}
      end
    end)
  end

  @doc "The instance an owner has on a world (any difficulty), or nil."
  @spec bound_instance(t(), owner(), non_neg_integer()) :: instance() | nil
  def bound_instance(dir, owner, world_id) do
    Enum.find_value(dir.bindings, fn
      {{^owner, ^world_id, _}, id} -> dir.instances[{world_id, id}]
      _ -> nil
    end)
  end

  @doc """
  Group membership checks for group-owned instances: `group_of` gives a
  character's current group id (or nil). Players who left the instance's group
  get a pending removal (deadline `now + countdown_ms`); players back in it
  have theirs cancelled. Returns `{started, cancelled, dir}` as
  `[{character_id, key, pid}]`.
  """
  @spec group_check(t(), (non_neg_integer() -> non_neg_integer() | nil), integer(), pos_integer()) ::
          {list(), list(), t()}
  def group_check(dir, group_of, now, countdown_ms) do
    Enum.reduce(dir.instances, {[], [], dir}, fn
      {key, %{owner: {:group, gid}, occupants: occupants}}, acc ->
        Enum.reduce(occupants, acc, fn {cid, pid}, {started, cancelled, dir} ->
          in_group? = group_of.(cid) == gid
          pending = dir.removals[cid]

          cond do
            not in_group? and is_nil(pending) ->
              dir = put_in(dir.removals[cid], %{key: key, deadline: now + countdown_ms})
              {[{cid, key, pid} | started], cancelled, dir}

            in_group? and pending != nil ->
              {started, [{cid, key, pid} | cancelled], %{dir | removals: Map.delete(dir.removals, cid)}}

            true ->
              {started, cancelled, dir}
          end
        end)

      _, acc ->
        acc
    end)
  end

  @doc "Pending removals whose countdown ran out: `[{character_id, key, pid}]` (and they're dropped)."
  @spec due_removals(t(), integer()) :: {list(), t()}
  def due_removals(dir, now) do
    {due, keep} = Enum.split_with(dir.removals, fn {_cid, r} -> r.deadline <= now end)

    out =
      for {cid, %{key: key}} <- due,
          pid = get_in(dir.instances, [key, :occupants, cid]),
          is_pid(pid),
          do: {cid, key, pid}

    {out, %{dir | removals: Map.new(keep)}}
  end

  @doc "A player asks to leave now (ClientLeavePendingRemovalInstance): its pending removal, if any."
  @spec take_removal(t(), non_neg_integer()) :: {{key(), pid()} | nil, t()}
  def take_removal(dir, character_id) do
    case dir.removals[character_id] do
      %{key: key} ->
        pid = get_in(dir.instances, [key, :occupants, character_id])
        {pid && {key, pid}, %{dir | removals: Map.delete(dir.removals, character_id)}}

      nil ->
        {nil, dir}
    end
  end

  @doc "The instance a character is in or loading into, or nil."
  @spec instance_of(t(), non_neg_integer()) :: instance() | nil
  def instance_of(dir, character_id) do
    Enum.find_value(dir.instances, fn {_key, i} ->
      if Map.has_key?(i.occupants, character_id) or Map.has_key?(i.reserved, character_id), do: i
    end)
  end
end
