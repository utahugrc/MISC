"""
Search for text in AGOL item JSON data with optional replace.
Useful for updating things like quad-words or URLs.
"""
import argparse
import getpass
import json
import sys

from arcgis.gis import GIS
from tqdm import tqdm


def replace_in_json(value, search_term, replace_text):
    if isinstance(value, str):
        return value.replace(search_term, replace_text), value.count(search_term)
    if isinstance(value, list):
        result = []
        count = 0
        for element in value:
            updated, replacements = replace_in_json(element, search_term, replace_text)
            result.append(updated)
            count += replacements
        return result, count
    if isinstance(value, dict):
        result = {}
        count = 0
        for key, element in value.items():
            updated_key, key_count = replace_in_json(key, search_term, replace_text)
            if updated_key in result:
                raise ValueError(f"Replacement would create duplicate JSON key: {updated_key!r}")
            updated, replacements = replace_in_json(element, search_term, replace_text)
            result[updated_key] = updated
            count += key_count + replacements
        return result, count
    return value, 0


def main(username, password, search_term, replace_text=None, apply=False):
    if apply and replace_text is None:
        raise ValueError("--apply requires --replace-text")
    if replace_text is not None and not search_term:
        raise ValueError("--search-term must not be empty when replacing")

    gis = GIS("https://utah.maps.arcgis.com", username, password)

    # Adjust query to search more broadly (e.g., org-wide) if needed
    items = gis.content.search(query=f"owner:{gis.users.me.username}", max_items=10_000)

    scanned = matched = skipped = read_errors = occurrences = updated = 0
    for item in tqdm(items, desc="Searching items", unit="item"):
        scanned += 1
        try:
            data = item.get_data()
        except Exception as exc:
            read_errors += 1
            tqdm.write(f"Could not read item {item.id}: {exc}", file=sys.stderr)
            continue
        if not isinstance(data, dict):
            skipped += 1
            continue

        label = f"{item.title} ({item.type}) - ID: {item.id}"
        if replace_text is None:
            _, count = replace_in_json(data, search_term, "")
            if count:
                matched += 1
                tqdm.write(label)

        try:
            updated_data, count = replace_in_json(data, search_term, replace_text)
        except ValueError as exc:
            raise ValueError(f"Cannot replace text in {label}: {exc}") from exc
        if not count:
            continue
        matched += 1
        occurrences += count
        if search_term == replace_text:
            tqdm.write(f"{label} - unchanged ({count} matches)")
        elif not apply:
            tqdm.write(f"{label} - would replace {count} occurrence(s)")
        else:
            if not item.update(item_properties={"text": json.dumps(updated_data)}):
                raise RuntimeError(f"Failed to update {label}")
            updated += 1
            tqdm.write(f"{label} - replaced {count} occurrence(s)")

    print("\nSummary:")
    print(f"Items scanned: {scanned}")
    print(f"Items matched: {matched}")
    print(f"Items skipped (non-dictionary data): {skipped}")
    print(f"Item read errors: {read_errors}")
    if replace_text is not None:
        print(f"Occurrences found: {occurrences}")
        print(f"Items updated: {updated}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="Search the current AGOL user's items."
    )
    parser.add_argument("--username", required=True, help="AGOL username")
    parser.add_argument(
        "--search-term", required=True, help="Text to find in item JSON data"
    )
    parser.add_argument(
        "--replace-text", help="Replace text in JSON strings and keys (dry run by default)"
    )
    parser.add_argument(
        "--apply", action="store_true", help="Apply replacements to matching items"
    )
    args = parser.parse_args()
    if args.apply and args.replace_text is None:
        parser.error("--apply requires --replace-text")
    if args.replace_text is not None and not args.search_term:
        parser.error("--search-term must not be empty when replacing")
    password = getpass.getpass("AGOL password: ")
    main(args.username, password, args.search_term, args.replace_text, args.apply)
