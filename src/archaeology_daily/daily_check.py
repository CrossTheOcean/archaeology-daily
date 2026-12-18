#!/usr/bin/env python3
"""Deterministic gates for the DSH-hosted archaeology daily task."""
from __future__ import annotations
import argparse, json, re, sys
from pathlib import Path

from archaeology_daily.paths import DEFAULT_ARCHIVE as ROOT
from archaeology_daily import report_pipeline


def parse_date(value: str) -> str:
    if re.fullmatch(r'\d{8}', value):
        return value
    if re.fullmatch(r'\d{4}-\d{2}-\d{2}', value):
        return value.replace('-', '')
    raise ValueError('date must be YYYYMMDD or YYYY-MM-DD')


def collector(day: str) -> dict:
    path = ROOT / 'ingest' / f'{day}_candidates.json'
    errors: list[str] = []
    detail: dict = {'ok': False, 'artifact': str(path), 'date': day}
    try:
        data = json.loads(path.read_text(encoding='utf-8'))
    except Exception as error:
        detail['errors'] = [f'候选 JSON 无法读取: {error}']
        return detail
    iso = f'{day[:4]}-{day[4:6]}-{day[6:]}'
    if data.get('run_date') != iso:
        errors.append(f"run_date 必须是 {iso}")
    items = data.get('candidates')
    if not isinstance(items, list) or not items:
        errors.append('candidates 必须是非空数组')
        items = []
    required = ['type', 'title', 'authors', 'source', 'url', 'doi_or_arxiv_id', 'published_date', 'date_evidence', 'abstract_or_summary', 'local_files', 'query']
    for index, item in enumerate(items, 1):
        if not isinstance(item, dict):
            errors.append(f'候选 {index} 不是对象')
            continue
        missing = [key for key in required if key not in item]
        if missing:
            errors.append(f'候选 {index} 缺字段 {missing}')
        if not item.get('title') or not item.get('url'):
            errors.append(f'候选 {index} 缺标题或链接')
        if not isinstance(item.get('local_files', []), (list, str)):
            errors.append(f'候选 {index} local_files 类型错误')
    raw = sorted((ROOT / 'index/arxiv_monitor').glob(f'{day}*'))
    if not raw:
        errors.append('没有当天原始检索记录')
    detail.update({'ok': not errors, 'candidate_count': len(items), 'raw_record_count': len(raw), 'errors': errors})
    return detail


def pending(day: str) -> dict:
    path = ROOT / 'reports' / f'archaeology_daily_report_{day}.pending'
    if not path.exists():
        return {'ok': False, 'errors': [f'待发布稿不存在: {path}']}
    return report_pipeline.validate(path, report_pipeline.default_parser(), ROOT, f'{day[:4]}-{day[4:6]}-{day[6:]}')


def final(day: str) -> dict:
    path = ROOT / 'reports' / f'archaeology_daily_report_{day}.md'
    if not path.exists():
        return {'ok': False, 'errors': [f'正式日报不存在: {path}']}
    return report_pipeline.validate(path, report_pipeline.default_parser(), ROOT, f'{day[:4]}-{day[4:6]}-{day[6:]}')


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('stage', choices=['collector', 'pending', 'final'])
    parser.add_argument('--date', required=True)
    args = parser.parse_args()
    day = parse_date(args.date)
    result = {'collector': collector, 'pending': pending, 'final': final}[args.stage](day)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    raise SystemExit(0 if result.get('ok') else 1)


if __name__ == '__main__':
    main()
