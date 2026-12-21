import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';

class ChecklistLineData {
  bool checked;
  final TextEditingController controller;
  final FocusNode focusNode;

  ChecklistLineData({
    required this.checked,
    required String text,
  })  : controller = TextEditingController(text: text),
        focusNode = FocusNode();

  void dispose() {
    controller.dispose();
    focusNode.dispose();
  }
}

/// Interactive visual checklist editor that synchronizes seamlessly with a
/// parent raw-content [TextEditingController] using `[ ] ` and `[x] ` lines.
class ChecklistItemsEditor extends StatefulWidget {
  final TextEditingController contentController;
  final StickyPalette palette;
  final bool autoFocusFirstEmpty;
  final bool expandable;
  final double textSize;

  const ChecklistItemsEditor({
    super.key,
    required this.contentController,
    required this.palette,
    this.autoFocusFirstEmpty = false,
    this.expandable = false,
    this.textSize = 15,
  });

  static final RegExp _checkLineRegex =
      RegExp(r'^\s*\[([ xX])\](?:\s+(.*))?$');
  static final RegExp _bulletPrefixRegex =
      RegExp(r'^\s*(?:[-*]\s+|•\s*)(.*)$');

  /// Converts plain/bullet/checklist content into normalized `[ ] ` / `[x] ` lines.
  static String normalizeAsChecklist(String raw) {
    final lines = raw.split('\n');
    final out = <String>[];
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final checkMatch = _checkLineRegex.firstMatch(trimmed);
      if (checkMatch != null) {
        final mark = checkMatch.group(1)?.toLowerCase() == 'x' ? 'x' : ' ';
        final body = (checkMatch.group(2) ?? '').trim();
        out.add('[$mark] $body');
        continue;
      }
      final bulletMatch = _bulletPrefixRegex.firstMatch(trimmed);
      if (bulletMatch != null) {
        out.add('[ ] ${(bulletMatch.group(1) ?? '').trim()}');
        continue;
      }
      out.add('[ ] $trimmed');
    }
    if (out.isEmpty) {
      return '[ ] ';
    }
    return out.join('\n');
  }

  /// Strips `[ ] ` / `[x] ` markers back into plain lines (preserving text).
  static String convertBackToPlainText(String raw) {
    return raw.split('\n').map((line) {
      final m = _checkLineRegex.firstMatch(line.trim());
      if (m != null) {
        return (m.group(2) ?? '').trim();
      }
      return line;
    }).join('\n');
  }

  /// Converts `[ ] ` / `[x] ` checklist items cleanly into bullet points
  /// (for example `• ...`) so switching modes never leaves raw brackets.
  static String convertChecklistToBullets(
    String raw, {
    String prefix = '• ',
  }) {
    final out = <String>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final checkMatch = _checkLineRegex.firstMatch(trimmed);
      if (checkMatch != null) {
        final body = (checkMatch.group(2) ?? '').trim();
        if (body.isNotEmpty) {
          out.add('$prefix$body');
        }
        continue;
      }
      final bulletMatch = _bulletPrefixRegex.firstMatch(trimmed);
      if (bulletMatch != null) {
        final body = (bulletMatch.group(1) ?? '').trim();
        if (body.isNotEmpty) {
          out.add('$prefix$body');
        }
        continue;
      }
      out.add('$prefix$trimmed');
    }
    return out.isEmpty ? prefix : out.join('\n');
  }

  /// Converts `[ ] ` / `[x] ` checklist items cleanly into `1. ...` lines.
  static String convertChecklistToNumbered(String raw) {
    final out = <String>[];
    var numIndex = 1;
    final numRegex = RegExp(r'^\d+[.)]\s+(.*)$');
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final checkMatch = _checkLineRegex.firstMatch(trimmed);
      final numMatch = numRegex.firstMatch(trimmed);
      final bulletMatch = _bulletPrefixRegex.firstMatch(trimmed);
      String body;
      if (checkMatch != null) {
        body = (checkMatch.group(2) ?? '').trim();
      } else if (numMatch != null) {
        body = (numMatch.group(1) ?? '').trim();
      } else if (bulletMatch != null) {
        body = (bulletMatch.group(1) ?? '').trim();
      } else {
        body = trimmed;
      }
      if (body.isNotEmpty) {
        out.add('${numIndex++}. $body');
      }
    }
    return out.isEmpty ? '1. ' : out.join('\n');
  }

  @override
  State<ChecklistItemsEditor> createState() => _ChecklistItemsEditorState();
}

class _ChecklistItemsEditorState extends State<ChecklistItemsEditor> {
  final List<ChecklistLineData> _items = [];
  final TextEditingController _leadingController = TextEditingController();
  String _leadingPlainText = '';
  bool _syncingOut = false;

  @override
  void initState() {
    super.initState();
    _parseFromRaw(widget.contentController.text);
    widget.contentController.addListener(_onExternalChange);
    if (widget.autoFocusFirstEmpty && _items.isNotEmpty) {
      final emptyIdx =
          _items.indexWhere((element) => element.controller.text.trim().isEmpty);
      if (emptyIdx != -1) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && emptyIdx < _items.length) {
            _items[emptyIdx].focusNode.requestFocus();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    widget.contentController.removeListener(_onExternalChange);
    _leadingController.dispose();
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  void _onExternalChange() {
    if (_syncingOut) return;
    _parseFromRaw(widget.contentController.text);
    if (mounted) setState(() {});
  }

  void _parseFromRaw(String raw) {
    for (final item in _items) {
      item.dispose();
    }
    _items.clear();

    final rawLines = raw.split('\n');
    final leading = <String>[];
    var seenChecklist = false;

    for (final line in rawLines) {
      final m = ChecklistItemsEditor._checkLineRegex.firstMatch(line);
      if (m != null) {
        seenChecklist = true;
        final checked = m.group(1)?.toLowerCase() == 'x';
        final text = (m.group(2) ?? '').trimRight();
        _items.add(ChecklistLineData(checked: checked, text: text));
      } else if (!seenChecklist && line.trim().isNotEmpty) {
        leading.add(line.trimRight());
      } else if (line.trim().isNotEmpty) {
        _items.add(ChecklistLineData(checked: false, text: line.trim()));
      }
    }

    _leadingPlainText = leading.join('\n');
    if (_leadingController.text != _leadingPlainText) {
      _leadingController.text = _leadingPlainText;
    }
    if (_items.isEmpty) {
      _items.add(ChecklistLineData(checked: false, text: ''));
    }
  }

  void _syncBackToController() {
    _syncingOut = true;
    _leadingPlainText = _leadingController.text;
    final serialized = <String>[];
    if (_leadingPlainText.trim().isNotEmpty) {
      serialized.add(_leadingPlainText.trim());
    }
    for (final item in _items) {
      final text = item.controller.text.trimRight();
      serialized.add('[${item.checked ? 'x' : ' '}] $text');
    }
    final nextText = serialized.join('\n');
    widget.contentController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    _syncingOut = false;
  }

  void _toggleItem(int index) {
    HapticFeedback.selectionClick();
    setState(() {
      _items[index].checked = !_items[index].checked;
    });
    _syncBackToController();
  }

  void _addItem({int? afterIndex}) {
    final insertIdx =
        afterIndex == null ? _items.length : (afterIndex + 1).clamp(0, _items.length);
    final newItem = ChecklistLineData(checked: false, text: '');
    setState(() {
      _items.insert(insertIdx, newItem);
    });
    _syncBackToController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) newItem.focusNode.requestFocus();
    });
  }

  void _removeItem(int index) {
    if (_items.length <= 1) {
      _items[0].controller.clear();
      setState(() => _items[0].checked = false);
      _syncBackToController();
      return;
    }
    final removed = _items.removeAt(index);
    removed.dispose();
    setState(() {});
    _syncBackToController();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final doneCount = _items.where((i) => i.checked).length;

    final listBody = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_leadingPlainText.trim().isNotEmpty ||
            _leadingController.text.isNotEmpty) ...[
          TextField(
            key: const Key('check_leading_plain_field'),
            controller: _leadingController,
            maxLines: null,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => _syncBackToController(),
            style: TextStyle(
              fontSize: widget.textSize - 1,
              color: p.mutedColor,
              height: 1.4,
            ),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.zero,
              border: InputBorder.none,
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (_items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '$doneCount / ${_items.length} completed',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: p.mutedColor.withOpacity(0.75),
              ),
            ),
          ),
        for (var i = 0; i < _items.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                GestureDetector(
                  key: Key('check_toggle_$i'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _toggleItem(i),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10, top: 2, bottom: 2),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color:
                            _items[i].checked ? p.foldColor : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: _items[i].checked
                              ? p.foldColor
                              : p.foldColor.withOpacity(0.85),
                          width: 1.8,
                        ),
                      ),
                      child: _items[i].checked
                          ? const Icon(
                              Icons.check_rounded,
                              size: 15,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
                ),
                Expanded(
                  child: TextField(
                    key: Key('check_item_field_$i'),
                    controller: _items[i].controller,
                    focusNode: _items[i].focusNode,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    maxLines: null,
                    onChanged: (value) {
                      if (value.contains('\n')) {
                        final parts = value.split('\n');
                        _items[i].controller.text = parts.first;
                        _items[i].controller.selection =
                            TextSelection.collapsed(
                          offset: parts.first.length,
                        );
                        var insertPos = i;
                        for (var k = 1; k < parts.length; k++) {
                          final clean = parts[k].trim();
                          if (clean.isEmpty && k < parts.length - 1) continue;
                          insertPos++;
                          _items.insert(
                            insertPos,
                            ChecklistLineData(checked: false, text: clean),
                          );
                        }
                        setState(() {});
                        _syncBackToController();
                        final focusTarget = insertPos;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && focusTarget < _items.length) {
                            _items[focusTarget].focusNode.requestFocus();
                          }
                        });
                        return;
                      }
                      _syncBackToController();
                    },
                    onSubmitted: (_) => _addItem(afterIndex: i),
                    style: TextStyle(
                      fontSize: widget.textSize,
                      height: 1.35,
                      decoration: _items[i].checked
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                      color: _items[i].checked
                          ? p.mutedColor.withOpacity(0.55)
                          : p.textColor,
                    ),
                    decoration: InputDecoration(
                      hintText: 'List item...',
                      hintStyle: TextStyle(
                        color: p.mutedColor.withOpacity(0.48),
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 4),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                GestureDetector(
                  key: Key('check_remove_$i'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _removeItem(i),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6, top: 4, bottom: 4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 17,
                      color: p.mutedColor.withOpacity(0.6),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 2),
        GestureDetector(
          key: const Key('add_check_item_btn'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _addItem(),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.add_rounded,
                  size: 18,
                  color: p.foldColor,
                ),
                const SizedBox(width: 6),
                Text(
                  'Add checkbox item',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: p.foldColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    if (widget.expandable) {
      return SingleChildScrollView(child: listBody);
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: SingleChildScrollView(child: listBody),
    );
  }
}
