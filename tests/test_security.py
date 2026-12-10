"""L'API refuse les inconnus (S8, étape 2).

Les trois cas du sujet — sans clé, mauvaise clé, bonne clé — plus ce qui ne doit PAS
changer : les sondes restent libres, et une API démarrée sans clé ne laisse passer personne.
"""

from __future__ import annotations

import pytest
from fastapi.testclient import TestClient


def test_sans_cle_401(anon_client, valid_payload):
    r = anon_client.post("/v1/predict", json=valid_payload)
    assert r.status_code == 401
    assert r.json()["detail"] == "clé absente ou invalide"


def test_mauvaise_cle_401(anon_client, valid_payload):
    r = anon_client.post("/v1/predict", json=valid_payload, headers={"X-API-Key": "pas-la-bonne"})
    assert r.status_code == 401
    assert r.json()["detail"] == "clé absente ou invalide"


def test_bonne_cle_200(anon_client, valid_payload, api_key):
    r = anon_client.post("/v1/predict", json=valid_payload, headers={"X-API-Key": api_key})
    assert r.status_code == 200
    assert r.json()["model_version"] == "0.0.0-test"


def test_sondes_sans_cle(anon_client):
    """/health et /ready doivent rester libres : ce sont les sondes de l'orchestrateur.

    Les protéger ferait échouer le HEALTHCHECK de l'image et le healthCheck ECS, qui
    tueraient la tâche en boucle — une panne causée par la sécurité elle-même.
    """
    assert anon_client.get("/health").status_code == 200
    assert anon_client.get("/ready").status_code == 200


def test_mauvaise_cle_ne_revele_rien(anon_client, valid_payload):
    """Clé absente et clé fausse donnent le MÊME code et le MÊME message.

    Distinguer les deux dirait à l'appelant qu'il a trouvé le bon nom d'en-tête.
    """
    sans = anon_client.post("/v1/predict", json=valid_payload)
    fausse = anon_client.post("/v1/predict", json=valid_payload, headers={"X-API-Key": "x"})
    assert (sans.status_code, sans.json()) == (fausse.status_code, fausse.json())


def test_api_sans_cle_configuree_ne_laisse_pas_passer(model_dir, monkeypatch):
    """API_KEY absente de l'environnement : 500, jamais 200.

    Une API qui démarrerait sans clé et servirait tout le monde serait pire qu'une API
    qui refuse de servir. L'erreur doit être bruyante.
    """
    monkeypatch.setenv("MODEL_DIR", str(model_dir))
    monkeypatch.delenv("MODEL_URI", raising=False)
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.delenv("API_KEY", raising=False)
    from velov.api.main import app

    with TestClient(app, raise_server_exceptions=False) as c:
        assert c.get("/ready").status_code == 200  # le service tourne
        r = c.post("/v1/predict", json={}, headers={"X-API-Key": "nimporte"})
        assert r.status_code == 500  # mais il ne prédit pour personne
        assert r.status_code != 200


def test_comparaison_en_temps_constant():
    """Régression : la comparaison doit passer par secrets.compare_digest, pas par ==.

    Une comparaison de chaînes s'arrête au premier caractère différent ; le temps de
    réponse laisse alors deviner la clé caractère par caractère.
    """
    import inspect

    from velov.api import security

    source = inspect.getsource(security.require_key)
    assert "compare_digest" in source
    assert "== expected" not in source


@pytest.mark.parametrize("header", ["x-api-key", "X-Api-Key", "X-API-KEY"])
def test_entete_insensible_a_la_casse(anon_client, valid_payload, api_key, header):
    """HTTP veut des noms d'en-tête insensibles à la casse : un client ne doit pas échouer
    parce qu'il écrit `x-api-key`."""
    r = anon_client.post("/v1/predict", json=valid_payload, headers={header: api_key})
    assert r.status_code == 200
