"""Unit tests for ai_server.py (no network, no API key needed).

    ~/ai_env/bin/python -m unittest test_ai_server -v      (inside WSL)

The Groq client is replaced by a fake, so the LLM path is tested too.
"""
import json
import os
import types
import unittest
from unittest import mock

os.environ.pop("GROQ_API_KEY", None)
os.environ.pop("GROQ_MODEL", None)
import ai_server as srv  # noqa: E402


def keyword(q):
    return srv.keyword_agent(q)[1]


class FakeClient:
    """Mimics the parts of the Groq SDK the server uses."""

    def __init__(self, reply="{}", models=("openai/gpt-oss-20b", "whisper-large-v3"),
                 fail_json_mode=False, transcript="open the map"):
        self.reply, self.calls = reply, []
        self.fail_json_mode = fail_json_mode
        self.models = types.SimpleNamespace(list=lambda: types.SimpleNamespace(
            data=[types.SimpleNamespace(id=m) for m in models]))
        self.chat = types.SimpleNamespace(completions=types.SimpleNamespace(create=self._create))
        self.audio = types.SimpleNamespace(transcriptions=types.SimpleNamespace(
            create=lambda **kw: types.SimpleNamespace(text=transcript)))

    def _create(self, **kw):
        self.calls.append(kw)
        if self.fail_json_mode and "response_format" in kw:
            raise RuntimeError("response_format json_object is not supported")
        msg = types.SimpleNamespace(content=self.reply)
        return types.SimpleNamespace(choices=[types.SimpleNamespace(message=msg)])


class KeywordAgent(unittest.TestCase):
    def test_navigation(self):
        self.assertEqual(keyword("open the map"), [{"type": "navigate", "screen": "ros_map"}])
        self.assertEqual(keyword("Show me the live camera feed!")[0]["screen"], "ros_camera")
        self.assertEqual(keyword("take me to the activity records")[0]["screen"], "activity_records")
        self.assertEqual(keyword("activity log please")[0]["screen"], "ros_activity")
        self.assertEqual(keyword("show yolo")[0]["screen"], "ros_yolo")
        self.assertEqual(keyword("where is the robot")[0]["screen"], "ros_map")

    def test_processes(self):
        self.assertEqual(keyword("start gazebo"), [{"type": "start_process", "process": "gazebo"}])
        self.assertEqual(keyword("please launch the ros bridge"),
                         [{"type": "start_process", "process": "rosbridge"}])
        self.assertEqual(keyword("stop yolo"), [{"type": "stop_process", "process": "yolo"}])
        self.assertEqual(keyword("kill the simulation"), [{"type": "stop_process", "process": "gazebo"}])
        self.assertEqual(keyword("start mock data"), [{"type": "start_process", "process": "mock"}])

    def test_all_and_robot(self):
        self.assertEqual(keyword("stop everything"), [{"type": "stop_all"}])
        self.assertEqual(keyword("start all"), [{"type": "start_all"}])
        self.assertEqual(keyword("stop the robot"), [{"type": "stop_robot"}])
        self.assertEqual(keyword("emergency!"), [{"type": "stop_robot"}])

    def test_goal(self):
        self.assertEqual(keyword("go to 1.5, -2"), [{"type": "send_goal", "x": 1.5, "y": -2.0}])
        self.assertEqual(keyword("drive to 3 and 4"), [{"type": "send_goal", "x": 3.0, "y": 4.0}])

    def test_unknown(self):
        say, actions = srv.keyword_agent("how many people came yesterday")
        self.assertEqual(actions, [])
        self.assertIn("simple commands", say)


class Sanitize(unittest.TestCase):
    def test_filters_bad_actions(self):
        say, actions = srv.sanitize({"say": "ok", "actions": [
            {"type": "navigate", "screen": "ros_map"},
            {"type": "navigate", "screen": "kitchen"},           # unknown screen
            {"type": "start_process", "process": "rm -rf"},     # unknown process
            {"type": "send_goal", "x": "1", "y": 2},             # numeric strings ok
            {"type": "send_goal", "x": "nan", "y": 2},           # not finite
            {"type": "format_disk"},                             # unknown type
            {"type": "stop_robot"},
        ]})
        self.assertEqual(say, "ok")
        self.assertEqual(actions, [
            {"type": "navigate", "screen": "ros_map"},
            {"type": "send_goal", "x": 1.0, "y": 2.0},
            {"type": "stop_robot"},
        ])

    def test_max_actions_and_doc_shape(self):
        many = {"actions": [{"type": "stop_robot"}] * 10}
        self.assertEqual(len(srv.sanitize(many)[1]), srv.MAX_ACTIONS)
        self.assertEqual(srv.sanitize({"screen": "ros_camera"})[1],
                         [{"type": "navigate", "screen": "ros_camera"}])
        self.assertEqual(srv.sanitize("nonsense"), ("", []))


class RunAgent(unittest.TestCase):
    def setUp(self):
        srv._model_cache.clear()

    def test_no_key_uses_keywords(self):
        with mock.patch.object(srv, "groq_client", return_value=None):
            r = srv.run_agent("open the map")
        self.assertEqual(r["engine"], "keywords")
        self.assertEqual(r["screen"], "ros_map")
        self.assertIn("No Groq API key", r["warning"])

    def test_llm_path(self):
        fake = FakeClient(reply=json.dumps({"say": "Opening the map.", "actions": [
            {"type": "navigate", "screen": "ros_map"}]}))
        with mock.patch.object(srv, "groq_client", return_value=fake), \
                mock.patch.object(srv, "groq_key", return_value=("k", "env")):
            r = srv.run_agent("where's my robot", {"rosbridge": True})
        self.assertEqual(r["engine"], "groq")
        self.assertEqual(r["model"], "openai/gpt-oss-20b")  # first preferred available
        self.assertEqual(r["actions"], [{"type": "navigate", "screen": "ros_map"}])
        prompt = fake.calls[0]["messages"]
        self.assertIn("ros_map", prompt[0]["content"])          # schema in the prompt
        self.assertIn('"rosbridge": true', prompt[1]["content"])  # app state sent

    def test_json_mode_rejected_then_retry(self):
        fake = FakeClient(reply='Sure! {"say": "Stopping.", "actions": [{"type": "stop_robot"}]}',
                          fail_json_mode=True)
        with mock.patch.object(srv, "groq_client", return_value=fake), \
                mock.patch.object(srv, "groq_key", return_value=("k", "env")):
            r = srv.run_agent("stop")
        self.assertEqual(r["actions"], [{"type": "stop_robot"}])
        self.assertEqual(len(fake.calls), 2)

    def test_llm_failure_falls_back(self):
        fake = FakeClient(reply="not json at all")
        with mock.patch.object(srv, "groq_client", return_value=fake), \
                mock.patch.object(srv, "groq_key", return_value=("k", "env")):
            r = srv.run_agent("start gazebo")
        self.assertEqual(r["engine"], "keywords")
        self.assertEqual(r["actions"], [{"type": "start_process", "process": "gazebo"}])
        self.assertIn("AI model failed", r["warning"])

    def test_model_choice(self):
        fake = FakeClient(models=("llama-3.1-8b-instant", "llama-3.3-70b-versatile"))
        with mock.patch.object(srv, "groq_key", return_value=("k2", "env")):
            self.assertEqual(srv.chat_model(fake), "llama-3.3-70b-versatile")
        fake = FakeClient(models=("whisper-large-v3", "some-new-model"))
        with mock.patch.object(srv, "groq_key", return_value=("k3", "env")):
            self.assertEqual(srv.chat_model(fake), "some-new-model")
        with mock.patch.dict(os.environ, {"GROQ_MODEL": "forced"}):
            self.assertEqual(srv.chat_model(fake), "forced")


class Endpoints(unittest.TestCase):
    """Through FastAPI's TestClient when httpx is installed."""

    @classmethod
    def setUpClass(cls):
        try:
            from fastapi.testclient import TestClient
        except Exception as e:  # httpx missing
            raise unittest.SkipTest(f"TestClient unavailable: {e}")
        cls.c = TestClient(srv.app)

    def test_text_and_voice(self):
        with mock.patch.object(srv, "groq_client", return_value=None):
            r = self.c.post("/ai", json={"query": "open the camera"}).json()
            self.assertEqual(r["screen"], "ros_camera")
            self.assertEqual(self.c.post("/ai", json={"query": " "}).status_code, 422)
            v = self.c.post("/ai/voice", files={"audio": ("a.wav", b"x" * 5000)})
            self.assertEqual(v.status_code, 503)  # voice needs a key
        fake = FakeClient(reply=json.dumps({"say": "Map.", "actions": [
            {"type": "navigate", "screen": "ros_map"}]}))
        with mock.patch.object(srv, "groq_client", return_value=fake), \
                mock.patch.object(srv, "groq_key", return_value=("k", "env")):
            v = self.c.post("/ai/voice", files={"audio": ("a.wav", b"x" * 5000)},
                            data={"context": '{"screen": "ros_drive"}'}).json()
            self.assertEqual(v["query"], "open the map")
            self.assertEqual(v["screen"], "ros_map")
            short = self.c.post("/ai/voice", files={"audio": ("a.wav", b"x" * 10)})
            self.assertEqual(short.status_code, 422)
        h = self.c.get("/ai/health").json()
        self.assertIn("groq_key", h)


if __name__ == "__main__":
    unittest.main()
