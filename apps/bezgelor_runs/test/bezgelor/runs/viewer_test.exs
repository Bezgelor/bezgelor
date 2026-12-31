defmodule Bezgelor.Runs.ViewerTest do
  @moduledoc "Where \"My runs\" links to (`RUN_FEED_VIEWER`): what counts as an address, and what goes into it."
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bezgelor.Runs

  @moduletag :no_client_data
  @viewer "https://viewer.example/{kind}/{id}"

  setup do
    before = Application.get_env(:bezgelor_runs, :viewer)

    on_exit(fn ->
      if before,
        do: Application.put_env(:bezgelor_runs, :viewer, before),
        else: Application.delete_env(:bezgelor_runs, :viewer)
    end)
  end

  defp checked(viewer) do
    Application.put_env(:bezgelor_runs, :viewer, viewer)
    log = capture_log(fn -> assert Runs.check_viewer() == :ok end)
    {Runs.link(:run, "an-id"), log}
  end

  test "an https address with both places in it" do
    assert checked(@viewer) == {"https://viewer.example/run/an-id", ""}

    assert checked("https://viewer.example/?what={kind}&of={id}") ==
             {"https://viewer.example/?what=run&of=an-id", ""}

    assert checked(nil) == {nil, ""}
  end

  test "anything else is off, and the log says so once" do
    for wrong <- [
          "http://viewer.example/{kind}/{id}",
          "javascript:alert('{kind}{id}')",
          "//viewer.example/{kind}/{id}",
          "viewer.example/{kind}/{id}",
          "https:///{kind}/{id}",
          "https://name:word@viewer.example/{kind}/{id}",
          "https://viewer.example/a b/{kind}/{id}",
          "https://viewer.example/{id}",
          "https://viewer.example/{kind}",
          "https://viewer.example/"
        ] do
      assert {nil, log} = checked(wrong), wrong
      assert length(String.split(log, "RUN_FEED_VIEWER")) == 2, wrong
      # (an address may have a secret in it)
      refute log =~ "viewer.example"
      assert capture_log(fn -> Runs.check_viewer() end) == ""
    end
  end

  test "the id goes in encoded, and is never taken for a place to fill" do
    Application.put_env(:bezgelor_runs, :viewer, @viewer)
    id = Ecto.UUID.generate()

    for kind <- [:player, :guild, :run],
        do: assert(Runs.link(kind, id) == "https://viewer.example/#{kind}/#{id}")

    assert Runs.link(:player, ~s(a/../b?c=1&d#"é{kind})) ==
             "https://viewer.example/player/a%2F..%2Fb%3Fc%3D1%26d%23%22%C3%A9%7Bkind%7D"

    assert_raise FunctionClauseError, fn -> Runs.link(:account, id) end
  end
end
