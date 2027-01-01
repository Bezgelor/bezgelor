# The units the zone scripts place at a position their source states, as one JSON document on stdout.
#
# usage: elixir tools/placement_check/script_units.exs ROOT      (ROOT holds apps/bezgelor_world/lib)
#
# A script places a unit with the action `{:spawn, creature, where, opts}` (BezgelorWorld.Script.Actions). This reads
# the source with Elixir's own parser, compiles nothing and runs no script: an expression is worked out when it is made
# only of literals, module attributes, loop variables over such values, the module's own functions and a few pure
# functions of the standard library (@pure). Everything else (a player's place, a plot of a residence, a row of a data
# file) is only known while the server runs; such a `:spawn` is listed under `open`, so the check can say what it
# does not see.
#
#   {"units": [{"file", "line", "creature", "position", "plot", "bound": {"map": [3404]}, "opts": {"keep_height": true}}],
#    "plugs": [{"file", "world", "creature", "position", "opts"}],
#    "open": [{"file", "line", "why"}]}
#
# `creature` is null where the script picks one of several. `plot`: the position is an offset on the plot of a housing
# plug, from the plot's middle and ground, as all those of `plugs` are (the units that @tables gives a plug's world).

defmodule ScriptUnits do
  @lib "apps/bezgelor_world/lib"
  # Functions that only compute: whole modules, and a few of Kernel's.
  @pure [Access, Enum, List, Map, Keyword, Tuple, Range, MapSet, Integer, Float, :math]
  @random [:random, :shuffle, :take_random]
  @kernel [
            :+,
            :-,
            :*,
            :/,
            :abs,
            :elem,
            :hd,
            :tl,
            :div,
            :rem,
            :round,
            :trunc,
            :length,
            :min,
            :max,
            :..,
            :..//,
            :++,
            :==,
            :!=
          ] ++
            [
              :<,
              :>,
              :<=,
              :>=,
              :in,
              :and,
              :or,
              :not,
              :{},
              :%{},
              :{},
              :fn,
              :->,
              :&,
              :|,
              :.,
              :__aliases__,
              :sigil_w,
              :<<>>,
              :when
            ] ++
            [
              :is_integer,
              :is_number,
              :is_float,
              :is_list,
              :is_map,
              :is_tuple,
              :is_atom,
              :is_nil,
              :tuple_size,
              :map_size,
              :**,
              :if
            ]
  # The module attributes that stand units on a housing plug: %{plug world => units}.
  @tables [
    {[:BezgelorWorld, :Housing, :PlugChallenges], :layouts},
    {[:BezgelorWorld, :Housing, :Plugs], :prop_units}
  ]
  # How deep a call of the module's own functions is followed.
  @depth 4
  # A table with more rows than this is not read row by row.
  @most 64
  # The options the check reads (units.py).
  @opts [
    :keep_height,
    :ground,
    :yaw,
    :pitch,
    :roll,
    :active_prop_id,
    :aboard,
    :ride,
    :display_info
  ]

  def main([root]) do
    Process.put(:sites, %{})

    for path <- Path.wildcard(Path.join([root, @lib, "**/*.ex"])) |> Enum.sort(),
        source = File.read!(path),
        String.contains?(source, "{:spawn,") or
          String.contains?(source, "use BezgelorWorld.Script") or tables?(path) do
      {path |> Path.relative_to(root), Code.string_to_quoted!(source, file: path)}
    end
    |> Enum.flat_map(fn {path, ast} -> for m <- modules(ast, []), do: Map.put(m, :file, path) end)
    |> read()
    |> json()
    |> IO.puts()
  end

  defp tables?(path),
    do:
      Enum.any?(@tables, fn {name, _} ->
        String.ends_with?(path, "/" <> Macro.underscore(Module.concat(name)) <> ".ex")
      end)

  # -- modules -------------------------------------------------------------------------------------------------------

  defp modules({:defmodule, _, [{:__aliases__, _, name}, [do: body]]}, outer) do
    name = outer ++ name
    forms = block(body)
    [%{name: name, forms: forms, defs: defs(forms)} | Enum.flat_map(forms, &modules(&1, name))]
  end

  defp modules({:__block__, _, forms}, outer), do: Enum.flat_map(forms, &modules(&1, outer))
  defp modules(_, _outer), do: []

  defp block({:__block__, _, forms}), do: forms
  defp block(form), do: [form]

  # {name, arity} => [{arguments, guard, body}], the clauses in order
  defp defs(forms) do
    for(
      {kind, _, [head, [{:do, body} | _]]} <- forms,
      kind in [:def, :defp],
      do: clause(head, body)
    )
    |> Enum.group_by(fn {name, args, _, _} -> {name, length(args)} end, fn {_, args, guard, body} ->
      {args, guard, body}
    end)
  end

  defp clause({:when, _, [head, guard]}, body), do: head |> clause(body) |> put_elem(2, guard)

  defp clause({name, _, args}, body),
    do: {name, if(is_list(args), do: Enum.map(args, &no_default/1), else: []), nil, unpipe(body)}

  defp no_default({:\\, _, [arg, _]}), do: arg
  defp no_default(arg), do: arg

  defp unpipe(ast) do
    Macro.postwalk(ast, fn
      {:|>, _, [left, {_, _, _} = right]} -> Macro.pipe(left, right, 0)
      other -> other
    end)
  end

  # -- reading -------------------------------------------------------------------------------------------------------

  defp read(modules) do
    bound = Map.new(modules, &{&1.name, binding_of(&1)})

    for m <- modules do
      m = Map.merge(m, %{bound: nearest(bound, m.name), attrs: %{}})

      # A script of several worlds runs in each of them, and can ask which one it is in.
      for bound <- each_world(m.bound) do
        Enum.reduce(m.forms, %{m | bound: bound}, fn
          {:@, _, [{name, _, [value]}]}, m -> attribute(m, name, value)
          {kind, _, [head, [{:do, _} | _]]}, m when kind in [:def, :defp] -> function(head, m)
          _, m -> m
        end)
      end
    end

    {Process.get(:sites) |> Enum.sort(),
     for(
       m <- modules,
       {name, table} <- @tables,
       m.name == name,
       unit <- on_plugs(m, table),
       do: unit
     )}
  end

  # A table that cannot be worked out any more must not go unseen.
  defp on_plugs(m, table) do
    m =
      Enum.reduce(
        m.forms,
        Map.merge(m, %{attrs: %{}, bound: %{}}),
        &if(match?({:@, _, [{_, _, [_]}]}, &1), do: set(&2, &1), else: &2)
      )

    worlds =
      case attribute_value(m, table) do
        {:ok, %{} = worlds} -> worlds
        :open -> raise "#{m.file}: @#{table} can no longer be worked out from the source"
      end

    for {world, units} <- Enum.sort(worlds),
        unit <- units,
        {creature, {x, y, z}, opts} <- plug_unit(unit) do
      %{
        file: m.file,
        world: world,
        creature: creature,
        position: [x / 1, y / 1, z / 1],
        opts: opts |> Map.take(@opts) |> Map.put(:keep_height, true)
      }
    end
  end

  defp set(m, {:@, _, [{name, _, [value]}]}), do: attribute(m, name, value)

  defp plug_unit({creature, offset, _yaw}), do: [{creature, offset, %{}}]
  defp plug_unit({creature, offset, _yaw, opts}), do: [{creature, offset, opts}]

  defp plug_unit(%{creature_id: id} = unit) do
    opts = Map.merge(unit, Map.get(unit, :spawn, %{}))

    for {offset, _yaw} <- Map.get(unit, :places) || [{unit.offset, unit.yaw}],
        do: {id, offset, opts}
  end

  # An attribute is worked out when it is first asked for, with the attributes set above it.
  defp attribute(m, name, value), do: put_in(m.attrs[name], {make_ref(), unpipe(value), m.attrs})

  defp attribute_value(m, name) do
    with {ref, ast, above} <- m.attrs[name] || :open do
      Process.get(ref) || tap(eval(ast, %{}, %{m | attrs: above}, 0), &Process.put(ref, &1))
    end
  end

  defp each_world(%{map: [_ | _] = worlds}), do: for(w <- worlds, do: %{map: [w]})
  defp each_world(bound), do: [bound]

  # Each function is read once with its parameters unknown; a call with known arguments reads it again.
  defp function(head, m) do
    {name, args, _, _} = clause(head, nil)
    clauses = Map.fetch!(m.defs, {name, length(args)})

    read = {:read, m.name, m.bound, name, length(args)}

    unless Process.get(read) do
      Process.put(read, true)
      for {_, _, body} <- clauses, do: walk(body, %{}, m, 0)
    end

    m
  end

  # What a script is bound to (`use BezgelorWorld.Script, map: 3404`); a module without a binding of its own (an event or a
  # room of an expedition) has that of the module it is named under.
  defp binding_of(m) do
    Enum.reduce(m.forms, {m |> Map.put(:attrs, %{}), nil}, fn
      {:@, _, [{name, _, [value]}]}, {m, bound} ->
        {attribute(m, name, value), bound}

      {:use, _, [{:__aliases__, _, [:BezgelorWorld, :Script]}, opts]}, {m, nil} ->
        keys =
          for {key, value} <- if(Keyword.keyword?(opts), do: opts, else: []),
              key in [:map, :creature, :quest, :public_event, :spell],
              do: {key, value}

        {m,
         Enum.find_value(keys, fn {key, value} ->
           case eval(unpipe(value), %{}, m, 0) do
             {:ok, ids} -> %{key => ids |> List.wrap() |> Enum.filter(&is_integer/1)}
             :open -> nil
           end
         end)}

      _, acc ->
        acc
    end)
    |> elem(1)
  end

  defp nearest(_bound, []), do: %{}
  defp nearest(bound, name), do: bound[name] || nearest(bound, Enum.drop(name, -1))

  # Every `:spawn` in a piece of code, with what is known of its variables (`env`).
  defp walk({:{}, meta, [:spawn, creature, where | rest]}, env, m, _depth),
    do: site(meta, creature, where, List.first(rest) || [], env, m)

  defp walk({:__block__, _, forms}, env, m, depth),
    do: steps(forms, env, m, depth, fn _ -> :ok end)

  defp walk({:case, _, [subject, [do: clauses]]}, env, m, depth) do
    walk(subject, env, m, depth)

    for value <- one_of(subject, env, m, depth), {:->, _, [[pattern], body]} <- clauses do
      pattern = unguarded(pattern)

      if value == :open or match(pattern, value) != :open,
        do: walk(body, bind(pattern, value, env), m, depth)
    end
  end

  defp walk({:for, _, args}, env, m, depth) do
    {steps, [body]} = Enum.split(args, -1)
    body = Keyword.get(List.wrap(body), :do)
    loop(steps, env, m, depth, &walk(body, &1, m, depth))
  end

  defp walk(
         {{:., _, [{:__aliases__, _, [:Enum]}, f]}, _,
          [list, {:fn, _, [{:->, _, [[pattern], body]}]}]},
         env,
         m,
         depth
       )
       when f in [:map, :flat_map, :each] do
    walk(list, env, m, depth)
    loop([{:<-, [], [pattern, list]}], env, m, depth, &walk(body, &1, m, depth))
  end

  defp walk(
         {{:., _, [{:__aliases__, _, [:Enum]}, f]} = call, meta, [list, {:&, _, [body]}]},
         env,
         m,
         depth
       )
       when f in [:map, :flat_map, :each] do
    item = {:captured, [], nil}
    body = Macro.prewalk(body, &if(match?({:&, _, [1]}, &1), do: item, else: &1))
    walk({call, meta, [list, {:fn, [], [{:->, [], [[item], body]}]}]}, env, m, depth)
  end

  defp walk({:->, _, [patterns, body]}, env, m, depth) do
    walk(body, Enum.reduce(patterns, env, &bind(&1, :open, &2)), m, depth)
  end

  defp walk({:with, _, args}, env, m, depth) do
    {forms, [last]} = Enum.split(args, -1)
    steps(forms, env, m, depth, &walk(Keyword.get(last, :do), &1, m, depth))
    walk(Keyword.get(last, :else), env, m, depth)
  end

  defp walk({name, _, args} = call, env, m, depth) when is_atom(name) and is_list(args) do
    Enum.each(args, &walk(&1, env, m, depth))
    clauses = m.defs[{name, length(args)}]

    if clauses && depth < @depth do
      values = Enum.map(args, &eval(&1, env, m, depth))

      if Enum.any?(values, &(&1 != :open)),
        do:
          Enum.each(chosen(clauses, values, m, depth), fn {body, env} ->
            walk(body, env, m, depth + 1)
          end)
    end

    call
  end

  defp walk({left, _, args}, env, m, depth) when is_list(args),
    do: Enum.each([left | args], &walk(&1, env, m, depth))

  defp walk({left, right}, env, m, depth), do: Enum.each([left, right], &walk(&1, env, m, depth))
  defp walk(list, env, m, depth) when is_list(list), do: Enum.each(list, &walk(&1, env, m, depth))
  defp walk(_, _env, _m, _depth), do: :ok

  # The forms of a block (or the steps of a `with`) in their order, then `done`: once for each value a name can have.
  defp steps([], env, _m, _depth, done), do: done.(env)

  defp steps([{op, _, [pattern, value]} | rest], env, m, depth, done) when op in [:=, :<-] do
    walk(value, env, m, depth)
    pattern = unguarded(pattern)

    for v <- one_of(value, env, m, depth), v == :open or match(pattern, v) != :open do
      steps(rest, bind(pattern, v, env), m, depth, done)
    end
  end

  defp steps([form | rest], env, m, depth, done) do
    walk(form, env, m, depth)
    steps(rest, env, m, depth, done)
  end

  defp unguarded({:when, _, [pattern, _]}), do: pattern
  defp unguarded(pattern), do: pattern

  # The clauses a call can take: those whose patterns do not refuse a known argument, up to the first that surely matches.
  defp chosen(clauses, values, m, depth) do
    Enum.reduce_while(clauses, [], fn {patterns, guard, body}, acc ->
      matches = Enum.zip_with(patterns, values, fn p, v -> {v, match(p, v)} end)

      if Enum.any?(matches, fn {v, got} -> v != :open and got == :open end) do
        {:cont, acc}
      else
        env =
          patterns |> Enum.zip(values) |> Enum.reduce(%{}, fn {p, v}, env -> bind(p, v, env) end)

        sure? = Enum.all?(matches, fn {_, got} -> got != :open end)

        case guard && eval(guard, env, m, depth) do
          {:ok, false} -> {:cont, acc}
          g when sure? and (g == nil or g == {:ok, true}) -> {:halt, acc ++ [{body, env}]}
          _ -> {:cont, acc ++ [{body, env}]}
        end
      end
    end)
  end

  # `for`: each value of a generator that is known; once with unknown variables for one that is not.
  defp loop([], env, _m, _depth, done), do: done.(env)

  defp loop([{:<-, _, [pattern, list]} | rest], env, m, depth, done) do
    pattern = unguarded(pattern)

    for values <- one_of(list, env, m, depth) do
      case values do
        {:ok, values} when is_list(values) or is_map(values) or is_struct(values, Range) ->
          for value <- values,
              match(pattern, {:ok, value}) != :open,
              do: loop(rest, bind(pattern, {:ok, value}, env), m, depth, done)

        _ ->
          loop(rest, bind(pattern, :open, env), m, depth, done)
      end
    end
  end

  defp loop([{:=, _, [pattern, value]} | rest], env, m, depth, done) do
    for v <- one_of(value, env, m, depth), do: loop(rest, bind(pattern, v, env), m, depth, done)
  end

  defp loop([filter | rest], env, m, depth, done) do
    case eval(filter, env, m, depth) do
      {:ok, no} when no in [nil, false] -> :ok
      _ -> loop(rest, env, m, depth, done)
    end
  end

  # -- one `:spawn` --------------------------------------------------------------------------------------------------

  defp site(meta, creature, where, opts, env, m) do
    at = {m.file, meta[:line]}
    {where, plot?} = on_plot(where)

    units =
      for {:ok, place} <- one_of(where, env, m, 0),
          {x, y, z} when is_number(x) and is_number(y) and is_number(z) <- List.wrap(place),
          opts = options(opts, env, m),
          # (on a platform the place is relative to it; `ground` stands the unit on the terrain there)
          not Enum.any?([:aboard, :ride, :ground], &is_map_key(opts, &1)) do
        id =
          with(
            {:ok, id} when is_integer(id) <- eval(creature, env, m, 0),
            do: id,
            else: (_ -> nil)
          )

        %{creature: id, position: [x / 1, y / 1, z / 1], plot: plot?, opts: opts, bound: m.bound}
      end

    found = Process.get(:sites)[at] || %{units: [], open: Macro.to_string(where)}

    Process.put(
      :sites,
      Map.put(Process.get(:sites), at, %{found | units: Enum.uniq(found.units ++ units)})
    )
  end

  # A unit of a housing plug: its place is an offset from the middle of the plot and its ground.
  defp on_plot({{:., _, [{:__aliases__, _, [:PlugChallenges]}, :place]}, _, [offset, _area]}),
    do: {offset, true}

  defp on_plot({{:., _, [{:__aliases__, _, [:Plot]}, :place]}, _, [_ctx, offset]}),
    do: {offset, true}

  defp on_plot(where), do: {where, false}

  # The options that are known; one whose value is not known counts as set, for the check then knows less of the unit.
  defp options({:++, _, [a, b]}, env, m), do: Map.merge(options(a, env, m), options(b, env, m))
  defp options({:%{}, _, pairs}, env, m), do: options(pairs, env, m)

  defp options(pairs, env, m) when is_list(pairs) do
    for {key, value} <- pairs, key in @opts, into: %{} do
      case eval(value, env, m, 0) do
        {:ok, v} when is_number(v) or is_boolean(v) or is_nil(v) -> {key, v}
        _ -> {key, true}
      end
    end
  end

  defp options(_, _env, _m), do: %{}

  # -- values --------------------------------------------------------------------------------------------------------

  # The values an expression can have: [{:ok, value}], or [:open]. A look into a known table with a key that is not
  # known gives each of its rows: the script puts a unit at each of them, one time or another.
  defp one_of(ast, env, m, depth) do
    with :open <- eval(ast, env, m, depth),
         [_ | _] = values when length(values) <= @most <- rows(ast, env, m, depth) do
      values
    else
      {:ok, value} -> [{:ok, value}]
      _ -> [:open]
    end
  end

  defp rows({{:., _, [Access, :get]}, _, [table, _key]}, env, m, depth),
    do: all_rows(table, env, m, depth)

  defp rows({{:., _, [{:__aliases__, _, [module]}, f]}, _, [table | _]}, env, m, depth)
       when {module, f} in [
              {:Map, :get},
              {:Map, :fetch!},
              {:Map, :fetch},
              {:Enum, :at},
              {:Enum, :random}
            ] do
    for row <- all_rows(table, env, m, depth), do: if(f == :fetch, do: {:ok, row}, else: row)
  end

  defp rows({{:., _, [table, field]}, _, []}, env, m, depth) when is_atom(field) do
    for {:ok, %{^field => value}} <- one_of(table, env, m, depth), do: {:ok, value}
  end

  defp rows(_ast, _env, _m, _depth), do: []

  defp all_rows(table, env, m, depth) do
    for {:ok, rows} <- one_of(table, env, m, depth),
        row <- if(is_map(rows), do: Map.values(rows), else: List.wrap(rows)),
        uniq: true,
        do: {:ok, row}
  end

  # {:ok, value} of an expression that only computes, or :open.
  defp eval(ast, env, m, depth) do
    with {:ok, pure} <- pure(ast, env, m, depth) do
      {{value, _}, _said} = Code.with_diagnostics(fn -> Code.eval_quoted(pure, [], __ENV__) end)
      {:ok, value}
    end
  rescue
    _ -> :open
  catch
    _, _ -> :open
  end

  # The expression with its known names replaced by their values, if only pure calls are left.
  defp pure(ast, env, m, depth) do
    {:ok, clean(ast, env, m, depth)}
  catch
    :open -> :open
  end

  defp clean({:@, _, [{name, _, context}]}, _env, m, _depth) when not is_list(context) do
    case attribute_value(m, name) do
      {:ok, value} -> Macro.escape(value)
      :open -> throw(:open)
    end
  end

  defp clean({name, _, context} = var, env, _m, _depth) when is_atom(name) and is_atom(context) do
    case env do
      %{^name => {:ok, value}} -> Macro.escape(value)
      %{^name => :inner} -> var
      _ -> throw(:open)
    end
  end

  defp clean({:fn, meta, clauses}, env, m, depth) do
    {:fn, meta,
     for {:->, am, [patterns, body]} <- clauses do
       {:->, am, [patterns, clean(body, inner(patterns, env), m, depth)]}
     end}
  end

  defp clean({:for, meta, args}, env, m, depth) do
    {args, _} =
      Enum.map_reduce(args, env, fn
        {op, am, [pattern, value]}, env when op in [:<-, :=] ->
          {{op, am, [pattern, clean(value, env, m, depth)]}, inner(pattern, env)}

        other, env ->
          {clean(other, env, m, depth), env}
      end)

    {:for, meta, args}
  end

  defp clean({:__block__, meta, forms}, env, m, depth) do
    {forms, _} =
      Enum.map_reduce(forms, env, fn
        {:=, am, [pattern, value]}, env ->
          {{:=, am, [pattern, clean(value, env, m, depth)]}, inner(pattern, env)}

        other, env ->
          {clean(other, env, m, depth), env}
      end)

    {:__block__, meta, forms}
  end

  defp clean({:&, _, [n]} = arg, env, _m, _depth) when is_integer(n),
    do: if(env[:&], do: arg, else: throw(:open))

  defp clean({:&, meta, [body]}, env, m, depth),
    do: {:&, meta, [clean(body, Map.put(env, :&, true), m, depth)]}

  # `ctx.world_id`: the world the script runs in
  defp clean({{:., _, [_, :world_id]}, _, []}, _env, %{bound: %{map: [world]}}, _depth), do: world

  defp clean({{:., dm, [module, f]}, meta, args}, env, m, depth) do
    module =
      case module do
        {:__aliases__, _, parts} -> Module.concat(parts)
        atom when is_atom(atom) -> atom
        value -> {:value, clean(value, env, m, depth)}
      end

    args = Enum.map(args, &clean(&1, env, m, depth))

    case module do
      {:value, value} when args == [] ->
        {{:., dm, [value, f]}, Keyword.put(meta, :no_parens, true), []}

      {:value, _} ->
        throw(:open)

      module ->
        if module in @pure and f not in @random,
          do: {{:., dm, [module, f]}, meta, args},
          else: throw(:open)
    end
  end

  defp clean({:., _, _}, _env, _m, _depth), do: throw(:open)
  defp clean({:%{}, _, [{:|, _, _}]}, _env, _m, _depth), do: throw(:open)

  defp clean({name, meta, args}, env, m, depth) when is_atom(name) and is_list(args) do
    clauses = m.defs[{name, length(args)}]

    cond do
      clauses && depth < @depth ->
        values = Enum.map(args, &eval(&1, env, m, depth))

        with false <- :open in values,
             [{body, env} | _] <- chosen(clauses, values, m, depth),
             {:ok, value} <- eval(last(body), block_env(body, env, m, depth + 1), m, depth + 1) do
          Macro.escape(value)
        else
          _ -> throw(:open)
        end

      name in @kernel ->
        {name, meta, Enum.map(args, &clean(&1, env, m, depth))}

      true ->
        throw(:open)
    end
  end

  defp clean({a, b}, env, m, depth), do: {clean(a, env, m, depth), clean(b, env, m, depth)}

  defp clean(list, env, m, depth) when is_list(list),
    do: Enum.map(list, &clean(&1, env, m, depth))

  defp clean(value, _env, _m, _depth) when is_atom(value) or is_number(value) or is_binary(value),
    do: value

  defp clean(_, _env, _m, _depth), do: throw(:open)

  defp last(body), do: body |> block() |> List.last()

  defp block_env(body, env, m, depth) do
    for {:=, _, [pattern, value]} <- body |> block() |> Enum.drop(-1), reduce: env do
      env -> bind(pattern, eval(value, env, m, depth), env)
    end
  end

  defp names(pattern) do
    {_, names} =
      Macro.prewalk(pattern, [], fn
        {name, _, context} = var, acc when is_atom(name) and is_atom(context) ->
          {var, [name | acc]}

        other, acc ->
          {other, acc}
      end)

    names
  end

  defp inner(pattern, env), do: Enum.reduce(names(pattern), env, &Map.put(&2, &1, :inner))

  # The variables of a pattern in `env`: their values when the value is known and matches, else unknown.
  defp bind(pattern, value, env) do
    case match(pattern, value) do
      :open -> Map.drop(env, names(pattern))
      bound -> Enum.reduce(bound, env, fn {name, v}, env -> Map.put(env, name, {:ok, v}) end)
    end
  end

  # The variables a pattern gives a known value, or :open.
  defp match(_pattern, :open), do: :open

  defp match(pattern, {:ok, value}) do
    {{_, bound}, _said} =
      Code.with_diagnostics(fn ->
        Code.eval_quoted({:=, [], [pattern, Macro.escape(value)]}, [], __ENV__)
      end)

    for {{name, _}, v} <- normal(bound), do: {name, v}
  rescue
    _ -> :open
  end

  defp normal(bound),
    do: Enum.map(bound, fn {name, v} -> {if(is_tuple(name), do: name, else: {name, nil}), v} end)

  # -- the document --------------------------------------------------------------------------------------------------

  defp json({sites, plugs}) do
    units =
      for {{file, line}, %{units: units}} <- sites, u <- units do
        bound =
          for {key, ids} <- u.bound,
              do: [
                ?",
                to_string(key),
                ?",
                ?:,
                inspect(ids, limit: :infinity, charlists: :as_lists)
              ]

        ~s({"file":"#{file}","line":#{line},#{facts(u)},"plot":#{u.plot},"bound":{#{Enum.join(bound, ",")}}})
      end

    plugs = for u <- plugs, do: ~s({"file":"#{u.file}","world":#{u.world},#{facts(u)}})

    open =
      for {{file, line}, %{units: [], open: why}} <- sites do
        why =
          why
          |> String.replace(~r/\s+/, " ")
          |> String.slice(0, 80)
          |> String.replace(~r/["\\]/, "'")

        ~s({"file":"#{file}","line":#{line},"why":"#{why}"})
      end

    ~s({"units":[\n#{Enum.join(units, ",\n")}\n],\n"plugs":[\n#{Enum.join(plugs, ",\n")}\n],\n"open":[\n#{Enum.join(open, ",\n")}\n]})
  end

  defp facts(u) do
    opts =
      for {key, v} <- Enum.sort(u.opts),
          do: [?", to_string(key), ?", ?:, if(is_nil(v), do: "null", else: to_string(v))]

    ~s("creature":#{u.creature || "null"},"position":#{inspect(u.position)},"opts":{#{Enum.join(opts, ",")}})
  end
end

ScriptUnits.main(System.argv())
