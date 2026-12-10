"""Où l'API va chercher son modèle (S7, étape 2).

Aucun appel réseau : le client S3 est remplacé par un faux. Ce qu'on vérifie, c'est la
logique de résolution et la protection contre une clé malveillante, pas boto3.
"""

from __future__ import annotations

from pathlib import Path

import pytest

from velov.api import model_source


def test_parse_s3_uri():
    assert model_source.parse_s3_uri("s3://velov-models-b07/models/v3") == ("velov-models-b07", "models/v3")


@pytest.mark.parametrize("uri", ["https://exemple.fr/modele", "s3://", "models/v3"])
def test_parse_s3_uri_rejects_invalid(uri):
    with pytest.raises(ValueError):
        model_source.parse_s3_uri(uri)


def test_resolve_falls_back_to_model_dir(monkeypatch):
    """Sans MODEL_URI, le comportement S1 à S6 est inchangé : MODEL_DIR, défaut `models`."""
    monkeypatch.delenv("MODEL_URI", raising=False)
    monkeypatch.setenv("MODEL_DIR", "/ailleurs/models")
    assert model_source.resolve_model_dir() == Path("/ailleurs/models")

    monkeypatch.delenv("MODEL_DIR", raising=False)
    assert model_source.resolve_model_dir() == Path("models")


def test_resolve_accepts_local_model_uri(monkeypatch, tmp_path):
    """La même image doit pouvoir être testée en local, sans S3, en ne changeant qu'un chemin."""
    monkeypatch.setenv("MODEL_URI", str(tmp_path))
    assert model_source.resolve_model_dir() == tmp_path


class _FakeS3:
    """Le strict minimum de l'interface boto3 utilisée par download_s3_prefix."""

    def __init__(self, keys: list[str]):
        self.keys = keys
        self.downloaded: list[tuple[str, str]] = []

    def get_paginator(self, _name):
        keys = self.keys

        class _Paginator:
            @staticmethod
            def paginate(**_kwargs):
                return [{"Contents": [{"Key": k} for k in keys]}]

        return _Paginator()

    def download_file(self, bucket, key, target):
        Path(target).write_text(f"{bucket}/{key}", encoding="utf-8")
        self.downloaded.append((key, target))


@pytest.fixture
def fake_boto3(monkeypatch):
    def _install(keys: list[str]) -> _FakeS3:
        fake = _FakeS3(keys)
        import sys
        import types

        module = types.ModuleType("boto3")
        module.client = lambda _service: fake
        monkeypatch.setitem(sys.modules, "boto3", module)
        return fake

    return _install


def test_download_preserves_tree(fake_boto3, tmp_path):
    fake = fake_boto3(["models/v3/metadata.json", "models/v3/model.joblib", "models/v3/mlflow-model/MLmodel"])
    model_source.download_s3_prefix("s3://seau/models/v3", tmp_path)

    assert (tmp_path / "metadata.json").exists()
    assert (tmp_path / "model.joblib").exists()
    assert (tmp_path / "mlflow-model" / "MLmodel").exists()
    assert len(fake.downloaded) == 3


def test_download_ignores_folder_markers(fake_boto3, tmp_path):
    """La console S3 crée des objets vides finissant par « / » : ce ne sont pas des fichiers."""
    fake_boto3(["models/v3/", "models/v3/metadata.json"])
    model_source.download_s3_prefix("s3://seau/models/v3", tmp_path)
    assert [p.name for p in tmp_path.iterdir()] == ["metadata.json"]


def test_download_refuses_key_escaping_destination(fake_boto3, tmp_path):
    """Une clé « ../../etc/passwd » écrirait hors du dossier temporaire : refusée."""
    fake_boto3(["models/v3/../../evade.txt"])
    with pytest.raises(ValueError, match="refusée"):
        model_source.download_s3_prefix("s3://seau/models/v3", tmp_path / "dest")


def test_download_empty_prefix_is_an_error(fake_boto3, tmp_path):
    """Préfixe vide ou droits insuffisants : on veut la cause dans les logs, pas un /ready en 200."""
    fake_boto3([])
    with pytest.raises(FileNotFoundError):
        model_source.download_s3_prefix("s3://seau/models/v9", tmp_path)
