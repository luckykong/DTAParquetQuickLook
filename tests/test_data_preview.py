"""Tests for the data preview helper (Resources/data_preview.py)."""

import json
import re
from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd
import pytest

import data_preview as dp


# ---------------------------------------------------------------------------
# Pure functions
# ---------------------------------------------------------------------------


def test_format_value_none():
    assert dp.format_value(None) == "<null>"


def test_format_value_nan():
    assert dp.format_value(float("nan")) == "<missing>"


def test_format_value_inf():
    assert dp.format_value(float("inf")) == "+inf"
    assert dp.format_value(float("-inf")) == "-inf"


def test_format_value_empty_string():
    assert dp.format_value("") == "<empty>"


def test_format_value_bytes():
    assert dp.format_value(b"\x01\x02") == "0x0102"


def test_format_value_datetime():
    assert dp.format_value(datetime(2020, 1, 2, 3, 4, 5)) == "2020-01-02T03:04:05"


def test_format_value_collapses_whitespace():
    assert dp.format_value("  a\n\tb  ") == "a b"


def test_display_width_ascii_and_cjk():
    assert dp.display_width("ab") == 2
    assert dp.display_width("中文") == 4
    assert dp.display_width("a中") == 3


def test_clip_short_text_unchanged():
    assert dp.clip("abc", 4) == "abc"


def test_clip_long_text_truncated():
    assert dp.clip("abcdef", 4) == "abc…"


def test_human_size():
    assert dp.human_size(0) == "0 B"
    assert dp.human_size(1024) == "1.0 KiB"
    assert dp.human_size(1536) == "1.5 KiB"


def test_can_offer_all_rows():
    assert dp.can_offer_all_rows(100, 10) is True
    assert dp.can_offer_all_rows(2001, 1) is False  # exceeds MAX_FULL_ROWS
    assert dp.can_offer_all_rows(1000, 200) is False  # exceeds MAX_FULL_CELLS
    assert dp.can_offer_all_rows(0, 5) is True
    assert dp.can_offer_all_rows(100, 0) is True  # no columns -> max(1, 0)


# ---------------------------------------------------------------------------
# Integration: DTA preview (text mode)
# ---------------------------------------------------------------------------


def _write_dta(path, nrows, with_labels=False):
    df = pd.DataFrame(
        {
            "a": np.arange(nrows, dtype=float),
            "b": [f"x{i}" for i in range(nrows)],
        }
    )
    kwargs = {"write_index": False}
    if with_labels:
        kwargs["variable_labels"] = {"a": "Numeric column", "b": "String column"}
    df.to_stata(str(path), **kwargs)


@pytest.mark.parametrize("nrows", [3, 50, 501, 2000, 2001])
def test_preview_dta_row_bounds(tmp_path, capsys, nrows):
    path = tmp_path / "test.dta"
    _write_dta(path, nrows)
    dp.preview_dta(path)
    out = capsys.readouterr().out
    assert "DATA PREVIEW" in out
    assert "Structure:" in out


def test_preview_dta_reports_row_count(tmp_path, capsys):
    path = tmp_path / "test.dta"
    _write_dta(path, 42)
    dp.preview_dta(path)
    out = capsys.readouterr().out
    assert "42 rows" in out
    assert "2 variables" in out


def test_preview_dta_missing_file_raises(tmp_path):
    with pytest.raises(FileNotFoundError):
        dp.preview_dta(tmp_path / "does-not-exist.dta")


# ---------------------------------------------------------------------------
# Integration: Parquet preview (text mode)
# ---------------------------------------------------------------------------


def _write_parquet(path, nrows):
    df = pd.DataFrame(
        {
            "a": np.arange(nrows, dtype=float),
            "b": [f"x{i}" for i in range(nrows)],
        }
    )
    df.to_parquet(str(path))


def test_preview_parquet_reports_structure(tmp_path, capsys):
    path = tmp_path / "test.parquet"
    _write_parquet(path, 10)
    dp.preview_parquet(path)
    out = capsys.readouterr().out
    assert "DATA PREVIEW" in out
    assert "Apache Parquet" in out
    assert "10 rows" in out


def test_preview_parquet_empty(tmp_path, capsys):
    path = tmp_path / "empty.parquet"
    pd.DataFrame({"a": pd.Series(dtype="float64")}).to_parquet(str(path))
    dp.preview_parquet(path)
    out = capsys.readouterr().out
    assert "DATA PREVIEW" in out


# ---------------------------------------------------------------------------
# DTA header parsing (no pandas private-attribute dependency)
# ---------------------------------------------------------------------------


@pytest.mark.parametrize("version", [114, 117, 118, 119])
def test_read_dta_header_matches_pandas(tmp_path, version):
    nrows = 123
    df = pd.DataFrame({"a": np.arange(nrows, dtype=float)})
    path = tmp_path / f"test_{version}.dta"
    df.to_stata(str(path), write_index=False, version=version)

    parsed_version, parsed_nobs = dp.read_dta_header(path)
    assert parsed_version == version
    assert parsed_nobs == nrows

    # Cross-check against pandas' own reported row count.
    with pd.io.stata.StataReader(
        path, convert_categoricals=False, convert_dates=True, preserve_dtypes=True
    ) as reader:
        reader.read(nrows=1, convert_categoricals=False, convert_dates=True, preserve_dtypes=True)
        assert int(reader._nobs) == nrows
        assert int(reader._format_version) == version


def test_read_dta_header_rejects_non_dta(tmp_path):
    path = tmp_path / "not.dta"
    path.write_bytes(b"this is not a dta file at all")
    with pytest.raises(ValueError):
        dp.read_dta_header(path)


# ---------------------------------------------------------------------------
# Value label matching
# ---------------------------------------------------------------------------


def test_value_label_for_matches_numpy_key_to_float_value():
    mapping = {np.int32(1): "Male", np.int32(2): "Female"}
    assert dp.value_label_for(mapping, 1.0) == "Male"
    assert dp.value_label_for(mapping, np.int8(2)) == "Female"
    assert dp.value_label_for(mapping, 3.0) is None
    assert dp.value_label_for(mapping, None) is None


# ---------------------------------------------------------------------------
# Metadata display (variable labels / value labels / data label / timestamp)
# ---------------------------------------------------------------------------


def _write_labeled_dta(path):
    df = pd.DataFrame({"sex": [1.0, 2.0, 1.0, np.nan]})
    df.to_stata(
        str(path),
        write_index=False,
        variable_labels={"sex": "Gender of respondent"},
        value_labels={"sex": {1.0: "Male", 2.0: "Female"}},
    )


def test_preview_dta_shows_metadata_by_default(tmp_path, capsys):
    path = tmp_path / "labeled.dta"
    _write_labeled_dta(path)
    assert dp.SHOW_METADATA is True  # default
    dp.preview_dta(path)
    out = capsys.readouterr().out
    assert "Gender of respondent" in out
    assert "Male" in out
    assert "Female" in out


def test_preview_dta_hides_metadata_when_disabled(tmp_path, capsys, monkeypatch):
    path = tmp_path / "labeled.dta"
    _write_labeled_dta(path)
    monkeypatch.setattr(dp, "SHOW_METADATA", False)
    dp.preview_dta(path)
    out = capsys.readouterr().out
    assert "Gender of respondent" not in out
    assert "Male" not in out


def test_preview_dta_html_includes_value_labels_and_label_row(
    tmp_path, capsys, monkeypatch
):
    path = tmp_path / "labeled.dta"
    _write_labeled_dta(path)
    monkeypatch.setattr(dp, "OUTPUT_HTML", True)
    dp.preview_dta(path)
    out = capsys.readouterr().out
    assert '<summary>Value labels</summary>' in out
    assert "Gender of respondent" in out
    assert 'class="label"' in out


def test_preview_dta_html_hides_metadata_when_disabled(
    tmp_path, capsys, monkeypatch
):
    path = tmp_path / "labeled.dta"
    _write_labeled_dta(path)
    monkeypatch.setattr(dp, "OUTPUT_HTML", True)
    monkeypatch.setattr(dp, "SHOW_METADATA", False)
    dp.preview_dta(path)
    out = capsys.readouterr().out
    assert '<summary>Value labels</summary>' not in out
    assert "Gender of respondent" not in out
    assert 'class="label"' not in out


# ---------------------------------------------------------------------------
# Boolean columns align right (regression guard)
# ---------------------------------------------------------------------------


def test_preview_boolean_column_is_numeric(tmp_path, capsys, monkeypatch):
    path = tmp_path / "bool.dta"
    pd.DataFrame({"flag": [True, False, True]}).to_stata(str(path), write_index=False)
    monkeypatch.setattr(dp, "OUTPUT_HTML", True)
    dp.preview_dta(path)
    out = capsys.readouterr().out
    # The boolean column should be marked numeric (right-aligned).
    assert "numeric" in out


def test_preview_parquet_html_omits_internal_metadata(tmp_path, capsys, monkeypatch):
    path = tmp_path / "test.parquet"
    pd.DataFrame({"a": [1.0, 2.0, 3.0]}).to_parquet(str(path))
    monkeypatch.setattr(dp, "OUTPUT_HTML", True)
    dp.preview_parquet(path)
    out = capsys.readouterr().out
    # pyarrow/pandas write internal blobs; these must not be shown as metadata.
    assert "ARROW:schema" not in out
    assert "pandas" not in out


# ---------------------------------------------------------------------------
# Per-column statistics (right-hand panel)
# ---------------------------------------------------------------------------


def test_compute_column_stats_numeric_and_categorical():
    columns = ["a", "b"]
    types = ["float64", "object"]
    values = {
        (0, 0): 1.0, (1, 0): 2.0, (2, 0): 3.0, (3, 0): None,
        (0, 1): "x", (1, 1): "x", (2, 1): "y", (3, 1): "x",
    }

    def value_at(row, col):
        return values[(row, col)]

    stats = dp.compute_column_stats(columns, types, 4, value_at, {"a": "数字列"})

    # numeric column
    assert stats[0]["label"] == "数字列"
    assert stats[0]["missing"] == 1
    assert stats[0]["missing_rate"] == "25.0%"
    assert stats[0]["unique"] == 3
    assert stats[0]["min"] == "1"
    assert stats[0]["max"] == "3"
    assert stats[0]["mean"] == "2"

    # categorical column
    assert stats[1]["unique"] == 2
    assert stats[1]["freq"][0] == {"value": "x", "count": 3}
    assert stats[1]["freq"][1] == {"value": "y", "count": 1}
    assert stats[1]["min"] is None  # non-numeric has no min/max/mean


@pytest.mark.parametrize("dtype", [np.int8, np.int16, np.int32, np.float32])
def test_compute_column_stats_mean_does_not_overflow(dtype):
    values = np.full(1000, 100, dtype=dtype)
    stats = dp.compute_column_stats(["a"], [str(dtype)], 1000, lambda row, _: values[row], {})
    assert stats[0]["mean"] == "100"


def test_compute_column_stats_all_missing():
    columns = ["a"]
    types = ["float64"]
    values = {(0, 0): np.nan, (1, 0): np.nan, (2, 0): np.nan}

    def value_at(row, col):
        return values[(row, col)]

    stats = dp.compute_column_stats(columns, types, 3, value_at, {})
    assert stats[0]["missing"] == 3
    assert stats[0]["missing_rate"] == "100.0%"
    assert stats[0]["unique"] == 0
    assert stats[0]["min"] is None
    assert stats[0]["mean"] is None
    assert stats[0]["freq"] == [{"value": "<missing>", "count": 3}]


# ---------------------------------------------------------------------------
# strL (long string) columns decode to text, not uint64 offsets
# ---------------------------------------------------------------------------


def test_preview_dta_strl_column_is_text(tmp_path, capsys):
    path = tmp_path / "strl.dta"
    long_text = "超长文本" * 1000  # >2045 chars -> strL
    df = pd.DataFrame({"sex": [1.0, 2.0], "long_text": [long_text, "短"]})
    # Include a value label to reproduce the ordering that broke strL: the
    # metadata is read after the data, but an earlier version read value_labels
    # first, which skipped strL decoding.
    df.to_stata(
        str(path),
        write_index=False,
        version=118,
        value_labels={"sex": {1.0: "男", 2.0: "女"}},
    )
    dp.preview_dta(path)
    out = capsys.readouterr().out
    assert "超长文本" in out  # decoded text, not a uint64 offset
    assert "短" in out


# ---------------------------------------------------------------------------
# Settings (config.json, passed as JSON by the render service)
# ---------------------------------------------------------------------------


def test_load_settings_defaults():
    for raw in (None, "", "not json", "[1]", "{}"):
        settings = dp.load_settings(raw)
        assert settings["initial_rows"] == 50
        assert settings["extended_rows"] == 500
        assert settings["max_full_rows"] == 2000
        assert settings["font_size"] == 11.5
        assert settings["show_metadata"] is True
        assert settings["show_stats"] is True
        assert settings["highlight_missing"] is False
        assert settings["value_label_mode"] == "code"
        assert settings["theme"] == "auto"


def test_load_settings_clamps_and_rejects_bad_values():
    settings = dp.load_settings(json.dumps({
        "initial_rows": 1,
        "max_full_cells": 10**9,
        "significant_digits": "many",
        "stats_top_n": True,
        "font_size": 13.5,
        "theme": "</style><script>",
        "value_label_mode": ["both"],
        "show_stats": 0,
        "show_metadata": "off",
    }))
    assert settings["initial_rows"] == 10
    assert settings["max_full_cells"] == 500_000
    assert settings["significant_digits"] == 10
    assert settings["stats_top_n"] == 5
    assert settings["font_size"] == 13.5
    assert settings["theme"] == "auto"
    assert settings["value_label_mode"] == "code"
    assert settings["show_stats"] is False
    assert settings["show_metadata"] is False


def test_load_settings_extended_rows_cover_initial_rows():
    settings = dp.load_settings('{"initial_rows": 800, "extended_rows": 100}')
    assert settings["extended_rows"] == 800


def test_settings_match_shared_header():
    header = (Path(__file__).parent.parent / "Shared/PreviewSettings.h").read_text()
    entries = re.findall(
        r"X\((\w+), (?:int|float), ([\d.]+), ([\d.]+), ([\d.]+)\)", header
    )
    shared = {key: tuple(map(float, numbers)) for key, *numbers in entries}
    # Used only outside the script.
    for key in ("timeout_seconds", "window_width", "window_height"):
        del shared[key]
    assert shared == {k: tuple(map(float, v)) for k, v in dp.NUMBER_SETTINGS.items()}

    defaults = dp.load_settings(None)
    bools = re.findall(r"X\((\w+), (YES|NO)\)", header)
    choices = re.findall(r'X\((\w+), "(\w+)"\)', header)
    assert len(bools) == 3 and len(choices) == 2
    for key, value in bools:
        assert defaults[key] is (value == "YES")
    for key, value in choices:
        assert defaults[key] == value


@pytest.mark.parametrize("value, digits, expected", [
    (3.14159265358979, 10, "3.141592654"),
    (3.14159265358979, 4, "3.142"),
    (3.14159265358979, 15, "3.14159265358979"),
    (2024.0, 3, "2024"),              # years and identifiers are never rounded
    (600519.0, 3, "600519"),
    (600519.25, 3, "600519"),
    (12345.678, 7, "12345.68"),
    (999.6, 3, "1000"),               # not 1e+03
    (-0.0123456, 3, "-0.0123"),
    (0.0, 3, "0"),
    (np.float32(0.1), 10, "0.1"),
    (np.float32(3.14159), 3, "3.14"),  # Stata "float"
    (np.float32(2024.0), 3, "2024"),
    (np.float32("nan"), 3, "<missing>"),
    (np.int32(1234567), 3, "1234567"),
    (True, 3, "True"),
])
def test_format_value_significant_digits(value, digits, expected):
    assert dp.format_value(value, digits) == expected


def test_partial_row_limit(monkeypatch):
    assert dp.partial_row_limit(3) == 500
    assert dp.partial_row_limit(5000) == 500  # the default is never reduced
    monkeypatch.setattr(dp, "EXTENDED_ROWS", 10_000)
    assert dp.partial_row_limit(5) == 10_000
    assert dp.partial_row_limit(50) == 2_000  # 100,000 cells
    assert dp.partial_row_limit(5000) == 500


def _html(capsys, monkeypatch, path, **settings):
    monkeypatch.setattr(dp, "OUTPUT_HTML", True)
    for name, value in settings.items():
        monkeypatch.setattr(dp, name, value)
    (dp.preview_dta if path.suffix == ".dta" else dp.preview_parquet)(path)
    return capsys.readouterr().out


def test_html_initial_rows_setting(tmp_path, capsys, monkeypatch):
    path = tmp_path / "test.dta"
    _write_dta(path, 120)
    out = _html(capsys, monkeypatch, path, INITIAL_ROWS=20)
    assert "First 20</label>" in out
    assert "tr:nth-child(n+21) { display: none; }" in out
    assert "All 120</label>" in out


@pytest.mark.parametrize("suffix", [".dta", ".parquet"])
def test_html_extended_rows_setting(tmp_path, capsys, monkeypatch, suffix):
    path = tmp_path / f"test{suffix}"
    (_write_dta if suffix == ".dta" else _write_parquet)(path, 3000)
    out = _html(capsys, monkeypatch, path, EXTENDED_ROWS=1200)
    assert "First 1,200</label>" in out
    assert out.count("<tr><td") == 1200


@pytest.mark.parametrize("mode, cell, tooltip", [
    ("code", ">1</span>", 'title="Male"'),
    ("label", ">Male</span>", 'title="1"'),
    ("both", ">1 · Male</span>", 'title="Male"'),
])
def test_html_value_label_mode(tmp_path, capsys, monkeypatch, mode, cell, tooltip):
    path = tmp_path / "labeled.dta"
    _write_labeled_dta(path)
    out = _html(capsys, monkeypatch, path, VALUE_LABEL_MODE=mode)
    assert cell in out
    assert tooltip in out
    top = json.loads(re.search(r"COLUMN_STATS = (.*);", out).group(1))[0]["freq"][0]
    assert top == {"value": {"code": "1", "label": "Male", "both": "1 · Male"}[mode], "count": 2}


def test_html_value_label_mode_needs_metadata(tmp_path, capsys, monkeypatch):
    path = tmp_path / "labeled.dta"
    _write_labeled_dta(path)
    out = _html(capsys, monkeypatch, path, VALUE_LABEL_MODE="label", SHOW_METADATA=False)
    assert "Male" not in out


def test_html_stats_panel_can_be_hidden(tmp_path, capsys, monkeypatch):
    path = tmp_path / "test.dta"
    _write_dta(path, 5)
    assert 'id="stat-panel"' in _html(capsys, monkeypatch, path)
    out = _html(capsys, monkeypatch, path, SHOW_STATS=False)
    assert 'id="stat-panel"' not in out
    assert "<script>" not in out
    assert out.rstrip().endswith("</html>")


def test_stats_keep_values_apart_with_low_precision(monkeypatch):
    monkeypatch.setattr(dp, "SIGNIFICANT_DIGITS", 3)
    values = [1.2341, 1.2342, 1.2342]
    stats = dp.compute_column_stats(["a"], ["float64"], 3, lambda row, _: values[row], {})
    assert stats[0]["unique"] == 2
    assert stats[0]["freq"][0] == {"value": "1.2342", "count": 2}
    assert stats[0]["min"] == "1.23"


def test_html_long_text_tooltip_and_appearance(tmp_path, capsys, monkeypatch):
    path = tmp_path / "text.parquet"
    text = "x" * 50 + "<b>"
    pd.DataFrame({"t": [text, "short", None]}).to_parquet(str(path))
    out = _html(
        capsys, monkeypatch, path,
        MAX_TEXT_WIDTH=20, FONT_SIZE=14.0, THEME="dark", HIGHLIGHT_MISSING=True,
    )
    assert f'title="{"x" * 50}&lt;b&gt;"' in out
    assert 'title="short"' not in out
    assert "color-scheme: dark; --font-size: 14px; --cell-width: 20ch;" in out
    assert "td.missing { background:" in out
