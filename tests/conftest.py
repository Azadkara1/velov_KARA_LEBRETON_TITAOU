"""Fixtures partagées : un petit modèle entraîné une seule fois par session de tests."""

from __future__ import annotations

from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from velov.data import simulate
from velov.train import train


@pytest.fixture(scope="session")
def model_dir(tmp_path_factory) -> Path:
    workdir = tmp_path_factory.mktemp("model")
    data_path = workdir / "history.csv"
    simulate(days=20, n_stations=3, seed=0).to_csv(data_path, index=False)
    out = workdir / "models"
    train(data_path, out, version="0.0.0-test", test_days=3)
    return out


# S8 : l'API exige X-API-Key sur les routes métier. Les tests existants ne décrivent pas
# l'authentification, ils décrivent le contrat de prédiction : le client de test porte donc
# la clé par défaut. Les trois cas 401 / 200 sont testés à part, dans test_security.py.
TEST_API_KEY = "cle-de-test-sans-valeur-hors-des-tests"


@pytest.fixture
def client(model_dir, monkeypatch):
    monkeypatch.setenv("MODEL_DIR", str(model_dir))
    monkeypatch.delenv("MODEL_URI", raising=False)
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.setenv("API_KEY", TEST_API_KEY)
    from velov.api.main import app

    with TestClient(app, headers={"X-API-Key": TEST_API_KEY}) as c:  # le "with" déclenche le lifespan
        yield c


@pytest.fixture
def api_key() -> str:
    """La clé que porte le client de test. Les tests de sécurité s'en servent explicitement."""
    return TEST_API_KEY


@pytest.fixture
def anon_client(model_dir, monkeypatch):
    """Le même client, SANS en-tête par défaut : pour les cas « appelant inconnu »."""
    monkeypatch.setenv("MODEL_DIR", str(model_dir))
    monkeypatch.delenv("MODEL_URI", raising=False)
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.setenv("API_KEY", TEST_API_KEY)
    from velov.api.main import app

    with TestClient(app) as c:
        yield c


@pytest.fixture
def valid_payload() -> dict:
    return {
        "station_id": 2,
        "timestamp": "2026-10-06T08:00:00+02:00",  # 8 h à Lyon, soit 6 h UTC
        "capacity": 20,
        "bikes_available": 12,
        "temperature": 14.5,
        "is_raining": False,
    }
