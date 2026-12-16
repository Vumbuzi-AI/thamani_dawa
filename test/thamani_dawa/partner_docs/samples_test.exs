defmodule ThamaniDawa.PartnerDocs.SamplesTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.PartnerDocs.Samples
  alias ThamaniDawa.PartnerDocs.Samples.Java
  alias ThamaniDawa.PartnerDocs.Spec

  @fixtures Path.expand("../../fixtures/partner_samples", __DIR__)
  # The goldens were written with this base URL; the default now follows the configured API host.
  @golden_base_url "https://api.thamanidawa.com/partner/v1"
  @api_key "tdp_test.key"
  @tmp_root Path.join(System.tmp_dir!(), "td_samples_#{System.unique_integer([:positive])}")

  setup_all do
    File.mkdir_p!(@tmp_root)
    File.write!(Path.join(@tmp_root, "manifest.csv"), "id\n1\n")
    File.write!(Path.join(@tmp_root, "requests.py"), python_stub())
    File.write!(Path.join(@tmp_root, "stub.mjs"), node_stub())
    on_exit(fn -> File.rm_rf(@tmp_root) end)
    :ok
  end

  defp cases do
    for op <- Spec.live_operations(),
        {variant, opts} <- Samples.variants(op),
        language <- Samples.languages(),
        do: {op, variant, Keyword.put_new(opts, :base_url, @golden_base_url), language}
  end

  defp golden_path(op, variant, language) do
    name = Enum.join([op.id, variant, Samples.extension(language)] |> Enum.reject(&is_nil/1), ".")
    Path.join(@fixtures, name)
  end

  defp sample!(op, language, opts) do
    {:ok, code} = Samples.generate(op, language, opts)
    code
  end

  describe "golden files" do
    test "every operation has a sample in every language" do
      assert length(cases()) >= length(Spec.live_operations()) * 4

      for op <- Spec.live_operations(), language <- Samples.languages() do
        assert {:ok, code} = Samples.generate(op, language)
        assert code =~ "TD_API_KEY"
      end
    end

    test "generated samples match the checked-in goldens (UPDATE_GOLDEN=1 rewrites them)" do
      update? = System.get_env("UPDATE_GOLDEN") == "1"

      for {op, variant, opts, language} <- cases() do
        path = golden_path(op, variant, language)
        code = sample!(op, language, opts)

        if update? do
          File.mkdir_p!(@fixtures)
          File.write!(path, code)
        else
          assert File.exists?(path), "missing golden #{Path.relative_to_cwd(path)}"

          assert File.read!(path) == code,
                 "#{Path.relative_to_cwd(path)} is stale; run UPDATE_GOLDEN=1 mix test"
        end
      end
    end

    test "there are no orphaned golden files" do
      expected =
        MapSet.new(
          for {op, variant, _, language} <- cases(), do: golden_path(op, variant, language)
        )

      actual = MapSet.new(Path.wildcard(Path.join(@fixtures, "*")))
      assert MapSet.to_list(MapSet.difference(actual, expected)) == []
    end
  end

  describe "contract rules" do
    test "Idempotency-Key appears exactly on the idempotent operations" do
      for {op, _variant, opts, language} <- cases() do
        code = sample!(op, language, opts)
        assert code =~ "Idempotency-Key" == op.idempotent?, "#{op.id} #{language}"
      end
    end

    test "base URL and path come from the contract" do
      {:ok, code} =
        Samples.generate("getOrder", :curl, base_url: "https://api.example.test/partner/v1/")

      assert code =~
               ~s("https://api.example.test/partner/v1/orders/7c9e6679-7425-40de-944b-e07fc1f90ae7")

      for op <- Spec.live_operations() do
        assert sample!(op, :curl, []) =~ op.path |> String.split("{") |> hd()
      end
    end

    test "the bearer key is read from the environment and never inlined" do
      for {op, _variant, opts, language} <- cases() do
        code = sample!(op, language, opts)
        refute code =~ "tdp_", "#{op.id} #{language}"
      end
    end

    test "named examples and media types are selectable" do
      assert {:ok, distributor} = Samples.generate("createShipment", :node)

      assert {:ok, manufacturer} =
               Samples.generate("createShipment", :node, example: "manufacturer")

      assert distributor != manufacturer

      assert {:ok, csv} = Samples.generate("createImport", :curl, media: "text/csv")
      assert csv =~ "Content-Type: text/csv"
      assert csv =~ "--data-binary @manifest.csv"
      assert csv =~ "mode=validate"
    end

    test "planned operations have no sample" do
      for op <- Spec.planned_operations(), language <- Samples.languages() do
        assert {:error, message} = Samples.generate(op, language)
        assert message =~ "planned"
      end
    end

    test "bad input returns an error instead of raising" do
      assert {:error, "Unknown operation" <> _} = Samples.generate("dropTables", :curl)
      assert {:error, "Unsupported language" <> _} = Samples.generate("getOrder", :ruby)

      assert {:error, "createShipment has no example" <> _} =
               Samples.generate("createShipment", :curl, example: "nope")

      assert {:error, "createOrder has no" <> _} =
               Samples.generate("createOrder", :curl, media: "text/csv")

      assert :error = Samples.parse_language("cobol")
      assert {:ok, :node} = Samples.parse_language("Node")
    end
  end

  describe "samples compile and behave" do
    @describetag :samples_runtime

    if System.find_executable("python3") do
      test "Python samples parse and send the contracted request" do
        for {op, variant, opts, :python} <- cases() do
          file = Path.join(@tmp_root, "#{op.id}_#{variant || "default"}.py")
          File.write!(file, sample!(op, :python, opts))
          {out, 0} = run("python3", [file], env: [{"PYTHONPATH", @tmp_root}])
          assert_request(op, opts, first_line_json(out), "#{op.id} python")
        end
      end
    else
      @tag skip: "python3 not installed"
      test "Python samples parse and send the contracted request", do: :ok
    end

    if System.find_executable("node") do
      test "Node samples parse and send the contracted request" do
        for {op, variant, opts, :node} <- cases() do
          file = Path.join(@tmp_root, "#{op.id}_#{variant || "default"}.mjs")
          File.write!(file, sample!(op, :node, opts))
          {out, 0} = run("node", ["--import", "./stub.mjs", file], [])
          assert_request(op, opts, first_line_json(out), "#{op.id} node")
        end
      end
    else
      @tag skip: "node not installed"
      test "Node samples parse and send the contracted request", do: :ok
    end

    if System.find_executable("javac") do
      test "Java samples compile" do
        for {op, variant, opts, :java} <- cases() do
          dir = Path.join(@tmp_root, "java_#{op.id}_#{variant || "default"}")
          File.mkdir_p!(dir)
          file = Path.join(dir, Java.class_name(op.id) <> ".java")
          File.write!(file, sample!(op, :java, opts))
          assert {_, 0} = run("javac", ["-d", dir, "--release", "17", file], []), "#{op.id}"
        end
      end
    else
      @tag skip: "javac not installed"
      test "Java samples compile", do: :ok
    end

    if System.find_executable("sh") do
      test "cURL samples are valid shell" do
        for {op, variant, opts, :curl} <- cases() do
          file = Path.join(@tmp_root, "#{op.id}_#{variant || "default"}.sh")
          File.write!(file, sample!(op, :curl, opts))
          assert {_, 0} = run("sh", ["-n", file], []), "#{op.id}"
        end
      end
    end

    # Samples print the response after the stub's request line.
    defp first_line_json(out), do: out |> String.split("\n", parts: 2) |> hd() |> Jason.decode!()

    defp run(cmd, args, opts) do
      env = [{"TD_API_KEY", @api_key} | Keyword.get(opts, :env, [])]
      System.cmd(cmd, args, cd: @tmp_root, env: env, stderr_to_stdout: true)
    end

    # Both runtime stubs print {method, url, headers, body} as JSON.
    defp assert_request(op, opts, sent, label) do
      assert sent["method"] == op.method |> to_string() |> String.upcase(), label
      assert URI.parse(sent["url"]).path == "/partner/v1" <> sample_path(op), label
      headers = Map.new(sent["headers"], fn {k, v} -> {String.downcase(k), v} end)
      assert headers["authorization"] == "Bearer " <> @api_key, label
      assert Map.has_key?(headers, "idempotency-key") == op.idempotent?, label

      {:ok, request} = Samples.request(op, opts)

      case request.body do
        nil -> assert sent["body"] == nil, label
        {:json, value} -> assert Jason.decode!(sent["body"]) == value, label
        {:csv, _} -> assert sent["body"] == "id\n1\n", label
      end
    end

    defp sample_path(op) do
      values =
        for %{"in" => "path", "name" => n} = p <- op.parameters, into: %{}, do: {n, p["example"]}

      ThamaniDawa.PartnerDocs.Spec.Operation.path_with(op, values)
    end

    defp python_stub do
      """
      import json, sys

      class _Response:
          status_code = 200
          def raise_for_status(self): pass
          def json(self): return {}

      def _call(method):
          def inner(url, headers=None, params=None, json=None, data=None, timeout=None):
              from urllib.parse import urlencode
              if params:
                  url = url + "?" + urlencode(params)
              body = None
              if json is not None:
                  import json as j
                  body = j.dumps(json)
              elif data is not None:
                  body = data.decode()
              import json as j
              print(j.dumps({"method": method.upper(), "url": url, "headers": headers, "body": body}))
              return _Response()
          return inner

      get = _call("get")
      post = _call("post")
      patch = _call("patch")
      delete = _call("delete")
      """
    end

    defp node_stub do
      """
      globalThis.fetch = async (url, init) => {
        const body = init.body === undefined ? null : init.body.toString();
        console.log(JSON.stringify({ method: init.method, url, headers: init.headers, body }));
        return new Response("{}", { status: 200 });
      };
      """
    end
  end
end
