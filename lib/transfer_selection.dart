import 'package:flutter/material.dart';

typedef TransferItem<T> = ({T value, String title, String? subtitle});
typedef TransferSelection<T> = ({List<T> items, bool option});

Future<TransferSelection<T>?> selectTransferItems<T>(
  BuildContext context, {
  required String title,
  required String action,
  required List<TransferItem<T>> items,
  String? description,
  String? optionLabel,
  String? optionDescription,
  Set<T> sensitive = const {},
  Map<T, T> requires = const {},
}) => showDialog<TransferSelection<T>>(
  context: context,
  builder: (_) => _TransferDialog(
    title: title,
    action: action,
    items: items,
    description: description,
    optionLabel: optionLabel,
    optionDescription: optionDescription,
    sensitive: sensitive,
    requires: requires,
  ),
);

class _TransferDialog<T> extends StatefulWidget {
  const _TransferDialog({
    required this.title,
    required this.action,
    required this.items,
    this.description,
    this.optionLabel,
    this.optionDescription,
    required this.sensitive,
    required this.requires,
  });

  final String title;
  final String action;
  final List<TransferItem<T>> items;
  final String? description;
  final String? optionLabel;
  final String? optionDescription;
  final Set<T> sensitive;
  final Map<T, T> requires;

  @override
  State<_TransferDialog<T>> createState() => _TransferDialogState<T>();
}

class _TransferDialogState<T> extends State<_TransferDialog<T>> {
  late final regular = {
    for (final item in widget.items)
      if (!widget.sensitive.contains(item.value)) item.value,
  };
  late final selected = {...regular};
  bool option = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: SizedBox(
      width: 500,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.description case final description?) Text(description),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('已选 ${selected.length} / ${widget.items.length}'),
              if (regular.isNotEmpty)
                TextButton(
                  onPressed:
                      selected.length == regular.length &&
                          selected.containsAll(regular)
                      ? null
                      : () => setState(() {
                          selected
                            ..clear()
                            ..addAll(regular);
                        }),
                  child: Text(widget.sensitive.isEmpty ? '全选' : '仅选普通项'),
                ),
              if (widget.sensitive.isNotEmpty)
                TextButton(
                  onPressed: selected.length == widget.items.length
                      ? null
                      : () => setState(
                          () => selected.addAll(
                            widget.items.map((item) => item.value),
                          ),
                        ),
                  child: const Text('全选（含敏感项）'),
                ),
              TextButton(
                onPressed: selected.isEmpty
                    ? null
                    : () => setState(selected.clear),
                child: const Text('取消全选'),
              ),
            ],
          ),
          for (final item in widget.items)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(item.title),
              subtitle: item.subtitle == null ? null : Text(item.subtitle!),
              value: selected.contains(item.value),
              onChanged:
                  widget.requires.containsKey(item.value) &&
                      !selected.contains(widget.requires[item.value])
                  ? null
                  : (checked) => setState(() {
                      if (checked == true) {
                        selected.add(item.value);
                      } else {
                        selected.remove(item.value);
                        selected.removeWhere(
                          (value) => widget.requires[value] == item.value,
                        );
                      }
                    }),
            ),
          if (widget.optionLabel case final label?) ...[
            const Divider(),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(label),
              subtitle: widget.optionDescription == null
                  ? null
                  : Text(widget.optionDescription!),
              value: option,
              onChanged: (checked) => setState(() => option = checked == true),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: selected.isEmpty
            ? null
            : () => Navigator.pop<TransferSelection<T>>(context, (
                items: [
                  for (final item in widget.items)
                    if (selected.contains(item.value)) item.value,
                ],
                option: option,
              )),
        child: Text(widget.action),
      ),
    ],
  );
}
