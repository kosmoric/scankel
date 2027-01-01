import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// Complete built-in localizations supporting:
/// - English (`en`, LTR)
/// - Arabic (`ar`, RTL)
/// - Kurdish Sorani (`ckb`, RTL)
class AppLocalizations {
  final Locale locale;

  const AppLocalizations(this.locale);

  static const List<Locale> supportedLocales = [
    Locale('en'),
    Locale('ar'),
    Locale('ckb'),
  ];

  bool get isRtl =>
      locale.languageCode == 'ar' || locale.languageCode == 'ckb';

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations) ??
        const AppLocalizations(Locale('en'));
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  String t(String key) {
    final code = locale.languageCode;
    final map = switch (code) {
      'ar' => _ar,
      'ckb' => _ckb,
      _ => _en,
    };
    return map[key] ?? _en[key] ?? key;
  }

  String pageOf(int current, int total) =>
      t('pageOf').replaceAll('{c}', '$current').replaceAll('{t}', '$total');

  String selectedCount(int count) =>
      t('selectedCount').replaceAll('{n}', '$count');

  String savedLocallyCount(int count) =>
      t('savedLocally').replaceAll('{n}', '$count');

  String deletePageConfirm(int pageNum) =>
      t('deletePageConfirm').replaceAll('{n}', '$pageNum');

  String emptyTrashConfirm(int count) =>
      t('emptyTrashConfirm').replaceAll('{n}', '$count');

  String deleteDocConfirm(String title) =>
      t('deleteDocConfirm').replaceAll('{title}', title);

  String splitDone(int count) =>
      t('splitDone').replaceAll('{n}', '$count');

  String exportedImages(int count, String ext, String size) =>
      t('exportedImages')
          .replaceAll('{n}', '$count')
          .replaceAll('{ext}', ext)
          .replaceAll('{size}', size);

  String downloadOcrPackBtn(String size) =>
      t('downloadOcrPackBtn').replaceAll('{size}', size);

  String deletePackConfirm(String name, String size) =>
      t('deletePackConfirm').replaceAll('{name}', name).replaceAll('{size}', size);

  String allPagesCount(int count) =>
      t('allPagesCount').replaceAll('{n}', '$count');

  String extractingPageOf(int current, int total) => t('extractingPageOf')
      .replaceAll('{c}', '$current')
      .replaceAll('{t}', '$total');

  String pdfProtectedWith(String algo) =>
      t('pdfProtectedWith').replaceAll('{algo}', algo);

  String cacheCleared(String size) =>
      t('cacheCleared').replaceAll('{size}', size);

  String get appName => 'Scankel';
  String get allDocuments => t('allDocuments');
  String get folders => t('folders');
  String get newFolder => t('newFolder');
  String get folderNameHint => t('folderNameHint');
  String get trash => t('trash');
  String get settings => t('settings');
  String get pdfTools => t('pdfTools');
  String get searchHint => t('searchHint');
  String get searchShort => t('searchShort');
  String get scan => t('scan');
  String get smartAiScan => t('smartAiScan');
  String get smartScanSubtitle => t('smartScanSubtitle');
  String get manualCamera => t('manualCamera');
  String get importFiles => t('importFiles');
  String get importAllFiles => t('importAllFiles');
  String get websiteLabel => t('websiteLabel');
  String get idCardBorderShort => t('idCardBorderShort');
  String get idCardMode => t('idCardMode');
  String get noDocuments => t('noDocuments');
  String get noDocumentsSub => t('noDocumentsSub');
  String get dropHint => t('dropHint');
  String get sort => t('sort');
  String get sortNewest => t('sortNewest');
  String get sortOldest => t('sortOldest');
  String get sortNameAsc => t('sortNameAsc');
  String get sortNameDesc => t('sortNameDesc');
  String get rename => t('rename');
  String get delete => t('delete');
  String get moveToFolder => t('moveToFolder');
  String get moveToTrash => t('moveToTrash');
  String get restore => t('restore');
  String get deletePermanently => t('deletePermanently');
  String get emptyTrash => t('emptyTrash');
  String get trashEmpty => t('trashEmpty');
  String get cancel => t('cancel');
  String get save => t('save');
  String get done => t('done');
  String get apply => t('apply');
  String get create => t('create');
  String get export => t('export');
  String get share => t('share');
  String get crop => t('crop');
  String get enhance => t('enhance');
  String get annotate => t('annotate');
  String get ocr => t('ocr');
  String get rotate => t('rotate');
  String get addPage => t('addPage');
  String get pages => t('pages');
  String get pageSingle => t('pageSingle');
  String get signature => t('signature');
  String get pen => t('pen');
  String get highlighter => t('highlighter');
  String get undo => t('undo');
  String get redo => t('redo');
  String get clear => t('clear');
  String get size => t('size');
  String get sliders => t('sliders');
  String get original => t('original');
  String get magicColor => t('magicColor');
  String get crispBw => t('crispBw');
  String get grayscale => t('grayscale');
  String get shadowRemoval => t('shadowRemoval');
  String get brightness => t('brightness');
  String get contrast => t('contrast');
  String get sharpness => t('sharpness');
  String get reset => t('reset');
  String get applyToAllPages => t('applyToAllPages');
  String get autoDetect => t('autoDetect');
  String get fullFrame => t('fullFrame');
  String get compression => t('compression');
  String get medium => t('medium');
  String get small => t('small');
  String get passwordProtect => t('passwordProtect');
  String get passwordHint => t('passwordHint');
  String get enterPasswordOrDisable => t('enterPasswordOrDisable');
  String get noWatermark => t('noWatermark');
  String get format => t('format');
  String get theme => t('theme');
  String get themeSystem => t('themeSystem');
  String get themeLight => t('themeLight');
  String get themeDark => t('themeDark');
  String get language => t('language');
  String get defaults => t('defaults');
  String get defaultFilter => t('defaultFilter');
  String get idCardCutBorder => t('idCardCutBorder');
  String get autoCapture => t('autoCapture');
  String get about => t('about');
  String get moreByKosmoric => t('moreByKosmoric');
  String get kynstelDesc => t('kynstelDesc');
  String get cutkelDesc => t('cutkelDesc');
  String get privacyNotice => t('privacyNotice');
  String get copyLink => t('copyLink');
  String get copied => t('copied');
  String get mergePdfs => t('mergePdfs');
  String get splitPdf => t('splitPdf');
  String get importPdf => t('importPdf');
  String get addPdf => t('addPdf');
  String get choosePdf => t('choosePdf');
  String get pagesOptional => t('pagesOptional');
  String get pagesRangeHint => t('pagesRangeHint');
  String get importPdfSubtitle => t('importPdfSubtitle');
  String get frontSide => t('frontSide');
  String get backSide => t('backSide');
  String get createIdPdf => t('createIdPdf');
  String get idCardLabel => t('idCardLabel');
  String get noOcrText => t('noOcrText');
  String get ocrAndroidNote => t('ocrAndroidNote');
  String get ocrSavedLocally => t('ocrSavedLocally');
  String get extractText => t('extractText');
  String get copyText => t('copyText');
  String get drawSignature => t('drawSignature');
  String get importSignature => t('importSignature');
  String get savedSignatures => t('savedSignatures');
  String get noSignatures => t('noSignatures');
  String get localStorage => t('localStorage');
  String get rootFolder => t('rootFolder');
  String get flash => t('flash');
  String get capture => t('capture');
  String get deleteCurrentPage => t('deleteCurrentPage');
  String get deleteLastPageConfirm => t('deleteLastPageConfirm');
  String get documentNotFound => t('documentNotFound');
  String get listView => t('listView');
  String get gridView => t('gridView');
  String get selectAll => t('selectAll');
  String get merge => t('merge');
  String get managePages => t('managePages');
  String get deleteSelected => t('deleteSelected');
  String get move => t('move');
  String get pdf => t('pdf');
  String get smartScan => t('smartScan');
  String get splitShareHint => t('splitShareHint');
  String get tabHome => t('tabHome');
  String get tabFiles => t('tabFiles');
  String get tabTools => t('tabTools');
  String get recents => t('recents');
  String get viewAll => t('viewAll');
  String get noRecentFiles => t('noRecentFiles');
  String get scanNewDocs => t('scanNewDocs');
  String get importImages => t('importImages');
  String get allTools => t('allTools');
  String get extractTextShort => t('extractTextShort');
  String get catImport => t('catImport');
  String get catConvert => t('catConvert');
  String get catUtilities => t('catUtilities');
  String get searchToolsHint => t('searchToolsHint');
  String get idPhotoMaker => t('idPhotoMaker');
  String get slidesMode => t('slidesMode');
  String get whiteboardMode => t('whiteboardMode');
  String get timestampTool => t('timestampTool');
  String get batchScan => t('batchScan');
  String get toWord => t('toWord');
  String get toExcel => t('toExcel');
  String get toPpt => t('toPpt');
  String get pdfToImages => t('pdfToImages');
  String get pdfToLongImage => t('pdfToLongImage');
  String get signTool => t('signTool');
  String get addWatermark => t('addWatermark');
  String get smartErase => t('smartErase');
  String get eraseMarks => t('eraseMarks');
  String get restorePhoto => t('restorePhoto');
  String get mergeFiles => t('mergeFiles');
  String get extractPdfPages => t('extractPdfPages');
  String get reorderPages => t('reorderPages');
  String get lockPdf => t('lockPdf');
  String get compressPdf => t('compressPdf');
  String get countCam => t('countCam');
  String get printTool => t('printTool');
  String get scanCode => t('scanCode');
  String get chooseFromLibrary => t('chooseFromLibrary');
  String get exportSinglePhoto => t('exportSinglePhoto');
  String get exportSheetA4 => t('exportSheetA4');
  String get exportSheet4x6 => t('exportSheet4x6');
  String get zoom => t('zoom');
  String get sensitivity => t('sensitivity');
  String get optionalNote => t('optionalNote');
  String get stampTextLabel => t('stampTextLabel');
  String get tiled => t('tiled');
  String get opacity => t('opacity');
  String get angle => t('angle');
  String get smartPatch => t('smartPatch');
  String get whiteout => t('whiteout');
  String get autoClean => t('autoClean');
  String get autoLevels => t('autoLevels');
  String get denoise => t('denoise');
  String get warmth => t('warmth');
  String get darkItems => t('darkItems');
  String get lightItems => t('lightItems');
  String get createQr => t('createQr');
  String get noQrFound => t('noQrFound');
  String get signDocument => t('signDocument');
  String get tabScan => t('tabScan');
  String get tabImport => t('tabImport');
  String get tabConvert => t('tabConvert');
  String get tabEdit => t('tabEdit');
  String get tabUtilities => t('tabUtilities');
  String get singleMode => t('singleMode');
  String get batchMode => t('batchMode');
  String get compareLabel => t('compareLabel');
  String get retake => t('retake');
  String get enhancing => t('enhancing');
  String get reviewTitle => t('reviewTitle');
  String get edit => t('edit');
  String get manageOcrPacks => t('manageOcrPacks');
  String get downloadPack => t('downloadPack');
  String get downloaded => t('downloaded');
  String get notDownloaded => t('notDownloaded');
  String get downloading => t('downloading');
  String get packEnglish => t('packEnglish');
  String get packArabic => t('packArabic');
  String get packKurdish => t('packKurdish');
  String get thisPage => t('thisPage');
  String get exportTxt => t('exportTxt');
  String get ocrOnDeviceReadyNote => t('ocrOnDeviceReadyNote');
  String get ocrPackMissingHint => t('ocrPackMissingHint');
  String get protectPdf => t('protectPdf');
  String get tierLight => t('tierLight');
  String get tierLightDesc => t('tierLightDesc');
  String get tierBalanced => t('tierBalanced');
  String get tierBalancedDesc => t('tierBalancedDesc');
  String get tierHigh => t('tierHigh');
  String get tierHighDesc => t('tierHighDesc');
  String get tierMaximum => t('tierMaximum');
  String get tierMaximumDesc => t('tierMaximumDesc');
  String get compressingPdf => t('compressingPdf');
  String get confirmPassword => t('confirmPassword');
  String get passwordsDoNotMatch => t('passwordsDoNotMatch');
  String get enterPassword => t('enterPassword');
  String get encryptingPdf => t('encryptingPdf');
  String get recommended => t('recommended');
  String get clearCache => t('clearCache');
  String get clearCacheConfirm => t('clearCacheConfirm');
  String get cacheAlreadyEmpty => t('cacheAlreadyEmpty');
  String get downloadCancelled => t('downloadCancelled');
  String get ocrDownloadNetworkError => t('ocrDownloadNetworkError');
  String get desktopTesseractHint => t('desktopTesseractHint');
  String get rc4AsciiPasswordHint => t('rc4AsciiPasswordHint');
  String get compressedNotSmaller => t('compressedNotSmaller');
  String get idCardInstructions => t('idCardInstructions');
  String get deleteSignatureConfirm => t('deleteSignatureConfirm');
  String get signatureSaved => t('signatureSaved');
  String get noBorderDetected => t('noBorderDetected');
  String get autoMode => t('autoMode');
  String get manualMode => t('manualMode');
  String get colorWhite => t('colorWhite');
  String get colorBlue => t('colorBlue');
  String get colorGray => t('colorGray');
  String get pillBg => t('pillBg');
  String get optionalNoteHint => t('optionalNoteHint');
  String get tierOriginal => t('tierOriginal');

  static const Map<String, String> _en = {
    'allDocuments': 'All Documents',
    'folders': 'Folders',
    'newFolder': 'New Folder',
    'folderNameHint': 'Folder name',
    'trash': 'Trash',
    'settings': 'Settings',
    'pdfTools': 'PDF Tools',
    'searchHint': 'Search documents or OCR text…',
    'searchShort': 'Search',
    'scan': 'Scan',
    'smartAiScan': 'Smart AI Scan',
    'smartScanSubtitle': 'On-device ML edge detection & crop',
    'manualCamera': 'Manual Camera',
    'importFiles': 'Import',
    'importAllFiles': 'Import Files',
    'websiteLabel': 'Website',
    'idCardBorderShort': 'ID Card cut border',
    'idCardMode': 'ID Card',
    'noDocuments': 'No documents yet',
    'noDocumentsSub': 'Scan with camera, import images or PDFs, or drop files here.',
    'dropHint': 'Drop images or PDFs to import',
    'sort': 'Sort',
    'sortNewest': 'Newest first',
    'sortOldest': 'Oldest first',
    'sortNameAsc': 'Name (A–Z)',
    'sortNameDesc': 'Name (Z–A)',
    'rename': 'Rename',
    'delete': 'Delete',
    'moveToFolder': 'Move to folder',
    'moveToTrash': 'Move to trash',
    'restore': 'Restore',
    'deletePermanently': 'Delete permanently',
    'emptyTrash': 'Empty Trash',
    'trashEmpty': 'Trash is empty',
    'cancel': 'Cancel',
    'save': 'Save',
    'done': 'Done',
    'apply': 'Apply',
    'create': 'Create',
    'export': 'Export',
    'share': 'Share',
    'crop': 'Crop',
    'enhance': 'Enhance',
    'annotate': 'Sign & Draw',
    'ocr': 'OCR Text',
    'rotate': 'Rotate',
    'addPage': 'Add Page',
    'pages': 'pages',
    'pageSingle': 'page',
    'signature': 'Signature',
    'pen': 'Pen',
    'highlighter': 'Highlight',
    'undo': 'Undo',
    'redo': 'Redo',
    'clear': 'Clear',
    'size': 'Size',
    'sliders': 'Sliders',
    'original': 'Original',
    'magicColor': 'Magic Color',
    'crispBw': 'Crisp B&W',
    'grayscale': 'Grayscale',
    'shadowRemoval': 'No Shadow',
    'brightness': 'Brightness',
    'contrast': 'Contrast',
    'sharpness': 'Sharpness',
    'reset': 'Reset',
    'applyToAllPages': 'Apply to all pages',
    'autoDetect': 'Auto-detect',
    'fullFrame': 'Full frame',
    'compression': 'Compression',
    'medium': 'Medium',
    'small': 'Small (Email)',
    'passwordProtect': 'Password protection',
    'passwordHint': 'Optional PDF password',
    'enterPasswordOrDisable': 'Enter a password or disable protection.',
    'noWatermark': 'No watermark',
    'format': 'Format',
    'theme': 'Theme',
    'themeSystem': 'System',
    'themeLight': 'Light',
    'themeDark': 'Dark',
    'language': 'Language',
    'defaults': 'Scanner Defaults',
    'defaultFilter': 'Default enhancement filter',
    'idCardCutBorder': 'Dashed cut border in ID Card PDF',
    'autoCapture': 'Auto-capture in Manual Camera',
    'savedLocally': '{n} saved locally',
    'about': 'About',
    'moreByKosmoric': 'More by Kosmoric',
    'kynstelDesc': 'AI platform by Kosmoric',
    'cutkelDesc': 'Free, open-source video editor',
    'privacyNotice':
        'No Ads · No Watermarks · No Accounts · Private & On-Device.',
    'copyLink': 'Copy link',
    'copied': 'Copied to clipboard',
    'mergePdfs': 'Merge PDFs',
    'splitPdf': 'Split PDF',
    'importPdf': 'Import PDF',
    'addPdf': 'Add PDF',
    'choosePdf': 'Choose PDF',
    'pagesOptional': 'Pages (optional)',
    'pagesRangeHint': 'e.g. 1,3-5 (leave blank for all pages)',
    'importPdfSubtitle':
        'Convert an existing PDF into editable pages to enhance, sign, or extract OCR text.',
    'frontSide': 'Front Side',
    'backSide': 'Back Side',
    'createIdPdf': 'Create A4 ID Card',
    'idCardLabel': 'ID Card',
    'noOcrText': 'No text extracted yet. Tap "Extract Text" to run on-device OCR.',
    'ocrAndroidNote':
        'Private on-device OCR supporting English, Arabic, and Kurdish Sorani via Tesseract 5 & ML Kit.',
    'ocrSavedLocally': 'OCR text saved locally.',
    'extractText': 'Extract Text',
    'copyText': 'Copy All',
    'drawSignature': 'Draw Signature',
    'importSignature': 'Import PNG',
    'savedSignatures': 'Saved Signatures',
    'noSignatures': 'No saved signatures yet',
    'localStorage': 'Local Storage Used',
    'rootFolder': 'No Folder (Root)',
    'flash': 'Flash',
    'capture': 'Capture',
    'pageOf': 'Page {c} / {t}',
    'deleteCurrentPage': 'Delete current page',
    'deleteLastPageConfirm': 'Delete the last page and remove this document?',
    'deletePageConfirm': 'Delete page {n}?',
    'documentNotFound': 'Document not found',
    'emptyTrashConfirm':
        'Permanently delete all {n} document(s) in Trash? This cannot be undone.',
    'deleteDocConfirm': 'Permanently delete "{title}"?',
    'listView': 'List View',
    'gridView': 'Grid View',
    'selectedCount': '{n} selected',
    'selectAll': 'Select all',
    'merge': 'Merge',
    'managePages': 'Manage Pages',
    'deleteSelected': 'Delete selected',
    'move': 'Move',
    'pdf': 'PDF',
    'smartScan': 'Smart Scan',
    'splitDone': 'Split into {n} PDF file(s).',
    'splitShareHint': 'Split into {n} PDF(s) — choose where to save or share.',
    'exportedImages': 'Exported {n} {ext} ({size})',
    'tabHome': 'Home',
    'tabFiles': 'Files',
    'tabTools': 'Tools',
    'recents': 'Recents',
    'viewAll': 'View All',
    'noRecentFiles': 'No Recent File',
    'scanNewDocs': 'Scan new docs',
    'importImages': 'Import Images',
    'allTools': 'All',
    'extractTextShort': 'Extract Text',
    'catImport': 'Import',
    'catConvert': 'Convert',
    'catUtilities': 'Utilities',
    'tabScan': 'Scan',
    'tabImport': 'Import',
    'tabConvert': 'Convert',
    'tabEdit': 'Edit',
    'tabUtilities': 'Utilities',
    'searchToolsHint': 'Search tools…',
    'idPhotoMaker': 'ID Photo Maker',
    'slidesMode': 'Slides',
    'whiteboardMode': 'Whiteboard',
    'timestampTool': 'Timestamp',
    'batchScan': 'Batch Scan',
    'toWord': 'To Word',
    'toExcel': 'To Excel',
    'toPpt': 'To PPT',
    'pdfToImages': 'PDF to Images',
    'pdfToLongImage': 'PDF to Long Image',
    'signTool': 'Sign',
    'addWatermark': 'Add Watermark',
    'smartErase': 'Smart Erase',
    'eraseMarks': 'Erase Marks',
    'restorePhoto': 'Restore Photo',
    'mergeFiles': 'Merge Files',
    'extractPdfPages': 'Extract PDF Pages',
    'reorderPages': 'Reorder Pages',
    'lockPdf': 'Lock',
    'compressPdf': 'Compress',
    'countCam': 'CountCam',
    'printTool': 'Print',
    'scanCode': 'Scan Code',
    'chooseFromLibrary': 'Choose from Library',
    'exportSinglePhoto': 'Single Photo (JPG)',
    'exportSheetA4': 'Printable Sheet (A4 PDF)',
    'exportSheet4x6': 'Printable Sheet (4×6" PDF)',
    'zoom': 'Zoom',
    'sensitivity': 'Sensitivity',
    'optionalNote': 'Optional note',
    'stampTextLabel': 'Custom stamp text',
    'tiled': 'Tiled',
    'opacity': 'Opacity',
    'angle': 'Angle',
    'smartPatch': 'Smart Patch',
    'whiteout': 'Whiteout',
    'autoClean': 'Auto Clean',
    'autoLevels': 'Auto Levels',
    'denoise': 'Denoise',
    'warmth': 'Warmth',
    'darkItems': 'Dark Items',
    'lightItems': 'Light Items',
    'createQr': 'Create QR',
    'noQrFound': 'No QR code detected in this image.',
    'signDocument': 'Sign a Document',
    'singleMode': 'Single',
    'batchMode': 'Batch',
    'compareLabel': 'Compare',
    'retake': 'Retake',
    'enhancing': 'Enhancing…',
    'reviewTitle': 'Review',
    'edit': 'Edit',
    'manageOcrPacks': 'OCR Language Packs',
    'downloadOcrPackBtn': 'Download Kurdish / Arabic OCR ({size})',
    'downloadPack': 'Download',
    'downloaded': 'Installed',
    'notDownloaded': 'Not downloaded',
    'downloading': 'Downloading…',
    'deletePackConfirm':
        'Delete {name} OCR language pack ({size})? You can re-download it anytime.',
    'packEnglish': 'English (Latin)',
    'packArabic': 'Arabic',
    'packKurdish': 'Kurdish Sorani (Arabic Script)',
    'thisPage': 'This Page',
    'allPagesCount': 'All Pages ({n})',
    'exportTxt': 'Export .txt',
    'extractingPageOf': 'Extracting page {c} / {t}…',
    'ocrOnDeviceReadyNote':
        'Private on-device OCR. Optional language packs are stored locally outside cache.',
    'ocrPackMissingHint':
        'Download this language pack once to extract Kurdish Sorani & Arabic text directly on your device.',
    'protectPdf': 'Protect PDF',
    'tierLight': 'Light',
    'tierLightDesc': 'Barely noticeable · 180 DPI',
    'tierBalanced': 'Balanced',
    'tierBalancedDesc': 'Recommended · 150 DPI',
    'tierHigh': 'High',
    'tierHighDesc': 'Small file · 120 DPI',
    'tierMaximum': 'Maximum',
    'tierMaximumDesc': 'Smallest size · 96 DPI',
    'compressingPdf': 'Compressing PDF…',
    'confirmPassword': 'Confirm password',
    'passwordsDoNotMatch': 'Passwords do not match.',
    'enterPassword': 'Enter a password to protect this PDF.',
    'encryptingPdf': 'Encrypting PDF…',
    'pdfProtectedWith': 'Protected ({algo})',
    'recommended': 'Recommended',
    'clearCache': 'Clear Cache',
    'clearCacheConfirm':
        'Clear temporary and export cache files? Your scanned documents, folders, signatures, and downloaded OCR packs will NOT be affected.',
    'cacheCleared': 'Cache cleared ({size} freed)',
    'cacheAlreadyEmpty': 'Cache is already empty.',
    'downloadCancelled': 'Download cancelled.',
    'ocrDownloadNetworkError':
        'Could not connect. Check your network connection and try downloading this OCR language pack again.',
    'desktopTesseractHint':
        'Install Tesseract OCR on this computer to extract Kurdish Sorani & Arabic text locally.',
    'rc4AsciiPasswordHint':
        'Desktop RC4-128 supports Latin/ASCII passwords best. Non-Latin characters may not match across readers.',
    'compressedNotSmaller':
        'Output is not smaller than the original (common on text-only PDFs). Try High or Maximum.',
    'idCardInstructions':
        'Scan or import both sides of an ID card. Scankel places front and back onto a single A4 PDF page at true ID-1 scale (85.6 × 53.98 mm).',
    'deleteSignatureConfirm': 'Delete this saved signature?',
    'signatureSaved': 'Signature saved locally.',
    'noBorderDetected': 'No strong border detected — adjust corners manually.',
    'autoMode': 'AUTO',
    'manualMode': 'MANUAL',
    'colorWhite': 'White',
    'colorBlue': 'Blue',
    'colorGray': 'Gray',
    'pillBg': 'Pill',
    'optionalNoteHint': 'Optional note (e.g. Site A)',
    'tierOriginal': 'Original',
  };

  static const Map<String, String> _ar = {
    'allDocuments': 'جميع المستندات',
    'folders': 'المجلدات',
    'newFolder': 'مجلد جديد',
    'folderNameHint': 'اسم المجلد',
    'trash': 'سلة المهملات',
    'settings': 'الإعدادات',
    'pdfTools': 'أدوات PDF',
    'searchHint': 'ابحث في المستندات أو نص OCR…',
    'searchShort': 'بحث',
    'scan': 'مسح ضوئي',
    'smartAiScan': 'مسح ذكي بالذكاء الاصطناعي',
    'smartScanSubtitle': 'اكتشاف الحواف والقص على الجهاز',
    'manualCamera': 'الكاميرا اليدوية',
    'importFiles': 'استيراد',
    'importAllFiles': 'استيراد الملفات',
    'websiteLabel': 'الموقع الإلكتروني',
    'idCardBorderShort': 'إطار قص الهوية',
    'idCardMode': 'بطاقة الهوية',
    'noDocuments': 'لا توجد مستندات بعد',
    'noDocumentsSub': 'امسح بالكاميرا أو استورد صوراً أو ملفات PDF أو أسقطها هنا.',
    'dropHint': 'أفلت الصور أو ملفات PDF للاستيراد',
    'sort': 'ترتيب',
    'sortNewest': 'الأحدث أولاً',
    'sortOldest': 'الأقدم أولاً',
    'sortNameAsc': 'الاسم (أ–ي)',
    'sortNameDesc': 'الاسم (ي–أ)',
    'rename': 'إعادة التسمية',
    'delete': 'حذف',
    'moveToFolder': 'نقل إلى مجلد',
    'moveToTrash': 'نقل إلى المهملات',
    'restore': 'استعادة',
    'deletePermanently': 'حذف نهائي',
    'emptyTrash': 'إفراغ المهملات',
    'trashEmpty': 'سلة المهملات فارغة',
    'cancel': 'إلغاء',
    'save': 'حفظ',
    'done': 'تم',
    'apply': 'تطبيق',
    'create': 'إنشاء',
    'export': 'تصدير',
    'share': 'مشاركة',
    'crop': 'قص',
    'enhance': 'تحسين',
    'annotate': 'توقيع ورسم',
    'ocr': 'استخراج النص',
    'rotate': 'تدوير',
    'addPage': 'إضافة صفحة',
    'pages': 'صفحات',
    'pageSingle': 'صفحة',
    'signature': 'التوقيع',
    'pen': 'قلم',
    'highlighter': 'تمييز',
    'undo': 'تراجع',
    'redo': 'إعادة',
    'clear': 'مسح',
    'size': 'الحجم',
    'sliders': 'تعديل يدوي',
    'original': 'أصلي',
    'magicColor': 'ألوان محسّنة',
    'crispBw': 'أبيض وأسود حاد',
    'grayscale': 'تدرج رمادي',
    'shadowRemoval': 'إزالة الظلال',
    'brightness': 'السطوع',
    'contrast': 'التباين',
    'sharpness': 'الحدة',
    'reset': 'إعادة ضبط',
    'applyToAllPages': 'تطبيق على جميع الصفحات',
    'autoDetect': 'اكتشاف تلقائي',
    'fullFrame': 'إطار كامل',
    'compression': 'الضغط',
    'medium': 'متوسط',
    'small': 'صغير (للبريد)',
    'passwordProtect': 'حماية بكلمة مرور',
    'passwordHint': 'كلمة مرور PDF اختيارية',
    'enterPasswordOrDisable': 'أدخل كلمة مرور أو عطّل الحماية.',
    'noWatermark': 'بلا علامة مائية',
    'format': 'الصيغة',
    'theme': 'المظهر',
    'themeSystem': 'تلقائي حسب النظام',
    'themeLight': 'فاتح',
    'themeDark': 'داكن',
    'language': 'اللغة',
    'defaults': 'الإعدادات الافتراضية',
    'defaultFilter': 'فلتر التحسين الافتراضي',
    'idCardCutBorder': 'إطار قص متقطع في PDF الهوية',
    'autoCapture': 'التقاط تلقائي في الكاميرا اليدوية',
    'savedLocally': '{n} محفوظ محلياً',
    'about': 'حول التطبيق',
    'moreByKosmoric': 'المزيد من Kosmoric',
    'kynstelDesc': 'منصة ذكاء اصطناعي من Kosmoric',
    'cutkelDesc': 'محرر فيديو مجاني ومفتوح المصدر',
    'privacyNotice': 'بلا إعلانات · بلا علامات مائية · بلا حسابات · خاص وعلى جهازك.',
    'copyLink': 'نسخ الرابط',
    'copied': 'تم النسخ',
    'mergePdfs': 'دمج ملفات PDF',
    'splitPdf': 'تقسيم PDF',
    'importPdf': 'استيراد PDF',
    'addPdf': 'إضافة PDF',
    'choosePdf': 'اختيار PDF',
    'pagesOptional': 'الصفحات (اختياري)',
    'pagesRangeHint': 'مثال: 1,3-5 (اتركه فارغاً لجميع الصفحات)',
    'importPdfSubtitle':
        'حوّل ملف PDF موجوداً إلى صفحات قابلة للتعديل للتحسين أو التوقيع أو استخراج النص.',
    'frontSide': 'الوجه الأمامي',
    'backSide': 'الوجه الخلفي',
    'createIdPdf': 'إنشاء هوية A4',
    'idCardLabel': 'بطاقة هوية',
    'noOcrText': 'لم يُستخرج نص بعد. اضغط على "استخراج النص" لتشغيل OCR على جهازك.',
    'ocrAndroidNote':
        'استخراج نص خاص على جهازك يدعم الإنجليزية والعربية والكردية السورانية عبر Tesseract 5 وML Kit.',
    'ocrSavedLocally': 'تم حفظ نص OCR محلياً.',
    'extractText': 'استخراج النص',
    'copyText': 'نسخ الكل',
    'drawSignature': 'رسم التوقيع',
    'importSignature': 'استيراد PNG',
    'savedSignatures': 'التوقيعات المحفوظة',
    'noSignatures': 'لا توجد توقيعات محفوظة',
    'localStorage': 'المساحة المحلية المستخدمة',
    'rootFolder': 'بدون مجلد',
    'flash': 'الفلاش',
    'capture': 'التقاط',
    'pageOf': 'صفحة {c} / {t}',
    'deleteCurrentPage': 'حذف الصفحة الحالية',
    'deleteLastPageConfirm': 'هل تريد حذف الصفحة الأخيرة وإزالة هذا المستند؟',
    'deletePageConfirm': 'حذف الصفحة {n}؟',
    'documentNotFound': 'المستند غير موجود',
    'emptyTrashConfirm':
        'هل تريد حذف جميع المستندات ({n}) نهائياً؟ لا يمكن التراجع عن هذا الإجراء.',
    'deleteDocConfirm': 'حذف "{title}" نهائياً؟',
    'listView': 'عرض قائمة',
    'gridView': 'عرض شبكة',
    'selectedCount': 'تم تحديد {n}',
    'selectAll': 'تحديد الكل',
    'merge': 'دمج',
    'managePages': 'إدارة الصفحات',
    'deleteSelected': 'حذف المحدد',
    'move': 'نقل',
    'pdf': 'PDF',
    'smartScan': 'مسح ذكي',
    'splitDone': 'تم التقسيم إلى {n} ملف PDF.',
    'splitShareHint': 'تم التقسيم إلى {n} ملف PDF — اختر مكان الحفظ أو المشاركة.',
    'exportedImages': 'تم تصدير {n} {ext} ({size})',
    'tabHome': 'الرئيسية',
    'tabFiles': 'الملفات',
    'tabTools': 'الأدوات',
    'recents': 'الأخيرة',
    'viewAll': 'عرض الكل',
    'noRecentFiles': 'لا توجد ملفات حديثة',
    'scanNewDocs': 'مسح مستند جديد',
    'importImages': 'استيراد صور',
    'allTools': 'الكل',
    'extractTextShort': 'استخراج النص',
    'catImport': 'استيراد',
    'catConvert': 'تحويل',
    'catUtilities': 'أدوات مساعدة',
    'tabScan': 'مسح',
    'tabImport': 'استيراد',
    'tabConvert': 'تحويل',
    'tabEdit': 'تعديل',
    'tabUtilities': 'مساعدة',
    'searchToolsHint': 'ابحث في الأدوات…',
    'idPhotoMaker': 'صانع صور الهوية',
    'slidesMode': 'شرائح',
    'whiteboardMode': 'سبورة',
    'timestampTool': 'طابع زمني',
    'batchScan': 'مسح دفعي',
    'toWord': 'إلى Word',
    'toExcel': 'إلى Excel',
    'toPpt': 'إلى PPT',
    'pdfToImages': 'PDF إلى صور',
    'pdfToLongImage': 'PDF إلى صورة طويلة',
    'signTool': 'توقيع',
    'addWatermark': 'إضافة علامة مائية',
    'smartErase': 'ممحاة ذكية',
    'eraseMarks': 'إزالة العلامات',
    'restorePhoto': 'ترميم الصورة',
    'mergeFiles': 'دمج الملفات',
    'extractPdfPages': 'استخراج صفحات PDF',
    'reorderPages': 'إعادة ترتيب الصفحات',
    'lockPdf': 'قفل',
    'compressPdf': 'ضغط',
    'countCam': 'عدّ العناصر',
    'printTool': 'طباعة',
    'scanCode': 'مسح رمز QR',
    'chooseFromLibrary': 'اختيار من المكتبة',
    'exportSinglePhoto': 'صورة مفردة (JPG)',
    'exportSheetA4': 'ورقة طباعة (A4 PDF)',
    'exportSheet4x6': 'ورقة طباعة (4×6 PDF)',
    'zoom': 'تكبير',
    'sensitivity': 'الحساسية',
    'optionalNote': 'ملاحظة اختيارية',
    'stampTextLabel': 'نص الختم المخصص',
    'tiled': 'مكرر',
    'opacity': 'الشفافية',
    'angle': 'الزاوية',
    'smartPatch': 'ترقيع ذكي',
    'whiteout': 'طمس أبيض',
    'autoClean': 'تنظيف تلقائي',
    'autoLevels': 'موازنة تلقائية',
    'denoise': 'تقليل التشويش',
    'warmth': 'الدفء',
    'darkItems': 'عناصر داكنة',
    'lightItems': 'عناصر فاتحة',
    'createQr': 'إنشاء QR',
    'noQrFound': 'لم يتم العثور على رمز QR في هذه الصورة.',
    'signDocument': 'توقيع مستند',
    'singleMode': 'مفرد',
    'batchMode': 'دفعي',
    'compareLabel': 'مقارنة',
    'retake': 'إعادة',
    'enhancing': 'جارٍ التحسين…',
    'reviewTitle': 'مراجعة',
    'edit': 'تعديل',
    'manageOcrPacks': 'حزم لغات OCR',
    'downloadOcrPackBtn': 'تنزيل OCR الكردية / العربية ({size})',
    'downloadPack': 'تنزيل',
    'downloaded': 'مثبّت',
    'notDownloaded': 'غير مثبّت',
    'downloading': 'جارٍ التنزيل…',
    'deletePackConfirm':
        'حذف حزمة لغة OCR "{name}" ({size})؟ يمكنك إعادة تنزيلها في أي وقت.',
    'packEnglish': 'الإنجليزية (لاتينية)',
    'packArabic': 'العربية',
    'packKurdish': 'الكردية السورانية (خط عربي)',
    'thisPage': 'هذه الصفحة',
    'allPagesCount': 'كل الصفحات ({n})',
    'exportTxt': 'تصدير .txt',
    'extractingPageOf': 'استخراج الصفحة {c} / {t}…',
    'ocrOnDeviceReadyNote':
        'استخراج نص خاص على جهازك. حزم اللغات الاختيارية تُحفظ محلياً خارج الذاكرة المؤقتة.',
    'ocrPackMissingHint':
        'نزّل حزمة اللغة مرة واحدة لاستخراج النصوص العربية والكردية السورانية مباشرة على جهازك.',
    'protectPdf': 'حماية PDF',
    'tierLight': 'خفيف',
    'tierLightDesc': 'غير ملحوظ تقريباً · 180 DPI',
    'tierBalanced': 'متوازن',
    'tierBalancedDesc': 'موصى به · 150 DPI',
    'tierHigh': 'عالي',
    'tierHighDesc': 'ملف صغير · 120 DPI',
    'tierMaximum': 'أقصى',
    'tierMaximumDesc': 'أصغر حجم · 96 DPI',
    'compressingPdf': 'جارٍ ضغط PDF…',
    'confirmPassword': 'تأكيد كلمة المرور',
    'passwordsDoNotMatch': 'كلمتا المرور غير متطابقتين.',
    'enterPassword': 'أدخل كلمة مرور لحماية ملف PDF.',
    'encryptingPdf': 'جارٍ تشفير PDF…',
    'pdfProtectedWith': 'محمي ({algo})',
    'recommended': 'موصى به',
    'clearCache': 'مسح الذاكرة المؤقتة',
    'clearCacheConfirm':
        'هل تريد مسح الملفات المؤقتة وملفات التصدير؟ لن تتأثر مستنداتك ومجلداتك وتوقيعاتك وحزم OCR.',
    'cacheCleared': 'تم مسح الذاكرة المؤقتة (تم تحرير {size})',
    'cacheAlreadyEmpty': 'الذاكرة المؤقتة فارغة بالفعل.',
    'downloadCancelled': 'تم إلغاء التنزيل.',
    'ocrDownloadNetworkError':
        'تعذّر الاتصال. تحقق من اتصالك بالشبكة وحاول تنزيل حزمة لغة OCR مجدداً.',
    'desktopTesseractHint':
        'ثبّت Tesseract OCR على هذا الجهاز لاستخراج العربية والكردية السورانية محلياً.',
    'rc4AsciiPasswordHint':
        'يدعم تشفير RC4-128 على سطح المكتب كلمات المرور اللاتينية/ASCII بشكل أفضل.',
    'compressedNotSmaller':
        'الملف الناتج ليس أصغر من الأصلي (شائع مع ملفات PDF النصية). جرّب خيار عالي أو أقصى.',
    'idCardInstructions':
        'امسح أو استورد وجهي بطاقة الهوية. يضع Scankel الوجهين في صفحة A4 واحدة بحجم ID-1 القياسي (85.6 × 53.98 مم).',
    'deleteSignatureConfirm': 'هل تريد حذف هذا التوقيع المحفوظ؟',
    'signatureSaved': 'تم حفظ التوقيع محلياً.',
    'noBorderDetected': 'لم يُكتشف إطار واضح — اضبط الزوايا يدوياً.',
    'autoMode': 'تلقائي',
    'manualMode': 'يدوي',
    'colorWhite': 'أبيض',
    'colorBlue': 'أزرق',
    'colorGray': 'رمادي',
    'pillBg': 'خلفية',
    'optionalNoteHint': 'ملاحظة اختيارية',
    'tierOriginal': 'أصلي',
  };

  static const Map<String, String> _ckb = {
    'allDocuments': 'هەموو بەڵگەنامەکان',
    'folders': 'فۆڵدەرەکان',
    'newFolder': 'فۆڵدەری نوێ',
    'folderNameHint': 'ناوی فۆڵدەر',
    'trash': 'زباڵەدان',
    'settings': 'ڕێکخستنەکان',
    'pdfTools': 'ئامرازەکانی PDF',
    'searchHint': 'گەڕان لە بەڵگەنامە یان دەقی OCR…',
    'searchShort': 'گەڕان',
    'scan': 'سکانکردن',
    'smartAiScan': 'سکانی زیرەکی AI',
    'smartScanSubtitle': 'دۆزینەوەی لێوار و بڕینی خۆکار لەسەر ئامێرەکە',
    'manualCamera': 'کامێرای دەستی',
    'importFiles': 'هاوردەکردن',
    'importAllFiles': 'هاوردەکردنی پەڕگە',
    'websiteLabel': 'ماڵپەڕ',
    'idCardBorderShort': 'چوارچێوەی بڕینی ناسنامە',
    'idCardMode': 'کارتی ناسنامە',
    'noDocuments': 'هێشتا هیچ بەڵگەنامەیەک نییە',
    'noDocumentsSub': 'بە کامێرا سکان بکە یان وێنە و PDF هاوردە بکە یان لێرە دایبنێ.',
    'dropHint': 'وێنە یان PDF دابنێ بۆ هاوردەکردن',
    'sort': 'ڕیزکردن',
    'sortNewest': 'نوێترین سەرەتا',
    'sortOldest': 'کۆنترین سەرەتا',
    'sortNameAsc': 'ناو (أ–ی)',
    'sortNameDesc': 'ناو (ی–أ)',
    'rename': 'گۆڕینی ناو',
    'delete': 'سڕینەوە',
    'moveToFolder': 'گواستنەوە بۆ فۆڵدەر',
    'moveToTrash': 'گواستنەوە بۆ زباڵەدان',
    'restore': 'گەڕاندنەوە',
    'deletePermanently': 'سڕینەوەی هەمیشەیی',
    'emptyTrash': 'بەتاڵکردنی زباڵەدان',
    'trashEmpty': 'زباڵەدان بەتاڵە',
    'cancel': 'هەڵوەشاندنەوە',
    'save': 'پاشەکەوتکردن',
    'done': 'تەواو',
    'apply': 'جێبەجێکردن',
    'create': 'دروستکردن',
    'export': 'هەناردەکردن',
    'share': 'هاوبەشکردن',
    'crop': 'بڕین',
    'enhance': 'باشترکردن',
    'annotate': 'واژۆ و کێشان',
    'ocr': 'دەرهێنانی دەق',
    'rotate': 'سووڕاندن',
    'addPage': 'زیادکردنی پەڕە',
    'pages': 'پەڕە',
    'pageSingle': 'پەڕە',
    'signature': 'واژۆ',
    'pen': 'قەڵەم',
    'highlighter': 'هایلایت',
    'undo': 'گەڕانەوە',
    'redo': 'دووبارەکردنەوە',
    'clear': 'پاککردنەوە',
    'size': 'قەبارە',
    'sliders': 'دەستکاریکردنی دەستی',
    'original': 'بنەڕەتی',
    'magicColor': 'ڕەنگی جادوویی',
    'crispBw': 'ڕەش و سپیی تیژ',
    'grayscale': 'ڕەساسی',
    'shadowRemoval': 'لابردنی سێبەر',
    'brightness': 'ڕووناکی',
    'contrast': 'کۆنتراست',
    'sharpness': 'تیژی',
    'reset': 'ڕێکخستنەوە',
    'applyToAllPages': 'جێبەجێکردن بۆ هەموو پەڕەکان',
    'autoDetect': 'دۆزینەوەی خۆکار',
    'fullFrame': 'تەواوی وێنە',
    'compression': 'پەستاندن',
    'medium': 'مامناوەند',
    'small': 'بچووک (ئیمەیڵ)',
    'passwordProtect': 'پاراستن بە وشەی نهێنی',
    'passwordHint': 'وشەی نهێنی PDF (ئارەزوومەندانە)',
    'enterPasswordOrDisable': 'وشەی نهێنی بنووسە یان پاراستنەکە ناچالاک بکە.',
    'noWatermark': 'بێ واتەرمارک',
    'format': 'فۆرمات',
    'theme': 'ڕووکار',
    'themeSystem': 'سیستەم',
    'themeLight': 'ڕووناک',
    'themeDark': 'تاریک',
    'language': 'زمان',
    'defaults': 'ڕێکخستنە بنەڕەتییەکان',
    'defaultFilter': 'فلتەری باشترکردنی بنەڕەتی',
    'idCardCutBorder': 'چوارچێوەی پچڕپچڕ لە PDFی ناسنامەدا',
    'autoCapture': 'گرتنی خۆکار لە کامێرای دەستیدا',
    'savedLocally': '{n} لەسەر ئامێرەکە پاشەکەوتکراوە',
    'about': 'دەربارە',
    'moreByKosmoric': 'بەرهەمەکانی تری Kosmoric',
    'kynstelDesc': 'پلاتفۆرمی AI لەلایەن Kosmoric',
    'cutkelDesc': 'دەستکاریکەری ڤیدیۆی بێبەرامبەر و سەرچاوە کراوە',
    'privacyNotice':
        'بێ ڕێکلام · بێ واتەرمارک · بێ هەژمار · تایبەت و لەسەر ئامێرەکەت.',
    'copyLink': 'کۆپیکردنی لینک',
    'copied': 'کۆپی کرا',
    'mergePdfs': 'تێکەڵکردنی PDF',
    'splitPdf': 'دابەشکردنی PDF',
    'importPdf': 'هاوردەکردنی PDF',
    'addPdf': 'زیادکردنی PDF',
    'choosePdf': 'هەڵبژاردنی PDF',
    'pagesOptional': 'پەڕەکان (ئارەزوومەندانە)',
    'pagesRangeHint': 'نموونە: 1,3-5 (بە بەتاڵی بهێڵە بۆ هەموو پەڕەکان)',
    'importPdfSubtitle':
        'PDFێکی هەبوو بگۆڕە بۆ پەڕەی دەستکاریکراو بۆ باشترکردن، واژۆکردن، یان دەرهێنانی دەق.',
    'frontSide': 'ڕووی پێشەوە',
    'backSide': 'ڕووی دواوە',
    'createIdPdf': 'دروستکردنی ناسنامەی A4',
    'idCardLabel': 'کارتی ناسنامە',
    'noOcrText': 'هێشتا دەق دەرنەهێنراوە. دوگمەی "دەرهێنانی دەق" دابگرە بۆ OCR لەسەر ئامێرەکەت.',
    'ocrAndroidNote':
        'دەرهێنانی دەقی تایبەت لەسەر ئامێرەکەت بۆ ئینگلیزی و عەرەبی و کوردیی سۆرانی بە Tesseract 5 و ML Kit.',
    'ocrSavedLocally': 'دەقی OCR لەسەر ئامێرەکە پاشەکەوتکرا.',
    'extractText': 'دەرهێنانی دەق',
    'copyText': 'کۆپیکردنی هەموو',
    'drawSignature': 'کێشانی واژۆ',
    'importSignature': 'هاوردەکردنی PNG',
    'savedSignatures': 'واژۆ پاشەکەوتکراوەکان',
    'noSignatures': 'هێشتا هیچ واژۆیەک پاشەکەوت نەکراوە',
    'localStorage': 'بۆشایی بەکارهاتوو',
    'rootFolder': 'بێ فۆڵدەر',
    'flash': 'فلاش',
    'capture': 'گرتن',
    'pageOf': 'پەڕە {c} / {t}',
    'deleteCurrentPage': 'سڕینەوەی ئەم پەڕەیە',
    'deleteLastPageConfirm': 'پەڕەی کۆتایی بسڕدرێتەوە و ئەم بەڵگەنامەیە لاببرێت؟',
    'deletePageConfirm': 'پەڕەی {n} بسڕدرێتەوە؟',
    'documentNotFound': 'بەڵگەنامەکە نەدۆزرایەوە',
    'emptyTrashConfirm':
        'هەموو {n} بەڵگەنامەکەی ناو زباڵەدان بۆ هەمیشە بسڕدرێنەوە؟ ئەم کارە ناگەڕێتەوە.',
    'deleteDocConfirm': '"{title}" بۆ هەمیشە بسڕدرێتەوە؟',
    'listView': 'پیشاندانی لیست',
    'gridView': 'پیشاندانی تۆڕ',
    'selectedCount': '{n} هەڵبژێردراوە',
    'selectAll': 'هەڵبژاردنی هەموو',
    'merge': 'تێکەڵکردن',
    'managePages': 'بەڕێوەبردنی پەڕەکان',
    'deleteSelected': 'سڕینەوەی هەڵبژێردراوەکان',
    'move': 'گواستنەوە',
    'pdf': 'PDF',
    'smartScan': 'سکانی زیرەک',
    'splitDone': 'دابەش کرا بۆ {n} پەڕگەی PDF.',
    'splitShareHint': 'دابەش کرا بۆ {n} پەڕگەی PDF — شوێنی پاشەکەوت یان هاوبەشکردن هەڵبژێرە.',
    'exportedImages': '{n} پەڕگەی {ext} هەناردە کرا ({size})',
    'tabHome': 'سەرەتا',
    'tabFiles': 'پەڕگەکان',
    'tabTools': 'ئامرازەکان',
    'recents': 'دوایینەکان',
    'viewAll': 'بینینی هەموو',
    'noRecentFiles': 'هیچ پەڕگەیەکی نوێ نییە',
    'scanNewDocs': 'سکانی بەڵگەنامەی نوێ',
    'importImages': 'هاوردەکردنی وێنە',
    'allTools': 'هەموو',
    'extractTextShort': 'دەرهێنانی دەق',
    'catImport': 'هاوردەکردن',
    'catConvert': 'گۆڕین',
    'catUtilities': 'ئامرازە یارمەتیدەرەکان',
    'tabScan': 'سکان',
    'tabImport': 'هاوردە',
    'tabConvert': 'گۆڕین',
    'tabEdit': 'دەستکاری',
    'tabUtilities': 'یارمەتیدەر',
    'searchToolsHint': 'گەڕان لە ئامرازەکان…',
    'idPhotoMaker': 'دروستکەری وێنەی ناسنامە',
    'slidesMode': 'سلاید',
    'whiteboardMode': 'تەختە سپی',
    'timestampTool': 'کات و بەروار',
    'batchScan': 'سکانی بەکۆمەڵ',
    'toWord': 'بۆ Word',
    'toExcel': 'بۆ Excel',
    'toPpt': 'بۆ PPT',
    'pdfToImages': 'PDF بۆ وێنە',
    'pdfToLongImage': 'PDF بۆ وێنەی درێژ',
    'signTool': 'واژۆ',
    'addWatermark': 'زیادکردنی واتەرمارک',
    'smartErase': 'سڕینەوەی زیرەک',
    'eraseMarks': 'لابردنی نیشانەکان',
    'restorePhoto': 'چاککردنەوەی وێنە',
    'mergeFiles': 'تێکەڵکردنی پەڕگەکان',
    'extractPdfPages': 'دەرهێنانی پەڕەی PDF',
    'reorderPages': 'ڕیزکردنەوەی پەڕەکان',
    'lockPdf': 'قفلکردن',
    'compressPdf': 'پەستکردن',
    'countCam': 'ژماردنی شتەکان',
    'printTool': 'چاپکردن',
    'scanCode': 'سکانی QR',
    'chooseFromLibrary': 'هەڵبژاردن لە کتێبخانە',
    'exportSinglePhoto': 'وێنەی تەنها (JPG)',
    'exportSheetA4': 'لاپەڕەی چاپ (A4 PDF)',
    'exportSheet4x6': 'لاپەڕەی چاپ (4×6 PDF)',
    'zoom': 'نزیککردنەوە',
    'sensitivity': 'هەستیاری',
    'optionalNote': 'تێبینی ئارەزوومەندانە',
    'stampTextLabel': 'دەقی مۆری تایبەت',
    'tiled': 'دووبارەکراو',
    'opacity': 'ڕوونی',
    'angle': 'گۆشە',
    'smartPatch': 'پینەکردنی زیرەک',
    'whiteout': 'سپی کردنەوە',
    'autoClean': 'پاککردنەوەی خۆکار',
    'autoLevels': 'هاوسەنگکردنی خۆکار',
    'denoise': 'کەمکردنەوەی تەڵخی',
    'warmth': 'گەرمی ڕەنگ',
    'darkItems': 'شتە تاریکەکان',
    'lightItems': 'شتە ڕووناکەکان',
    'createQr': 'دروستکردنی QR',
    'noQrFound': 'هیچ کۆدی QR لەم وێنەیەدا نەدۆزرایەوە.',
    'signDocument': 'واژۆکردنی بەڵگەنامە',
    'singleMode': 'تاک',
    'batchMode': 'بەکۆمەڵ',
    'compareLabel': 'بەراورد',
    'retake': 'دووبارە',
    'enhancing': 'باشتر دەکرێت…',
    'reviewTitle': 'پێداچوونەوە',
    'edit': 'دەستکاری',
    'manageOcrPacks': 'پاکێجەکانی زمانی OCR',
    'downloadOcrPackBtn': 'داگرتنی OCRی کوردی / عەرەبی ({size})',
    'downloadPack': 'داگرتن',
    'downloaded': 'دامەزراوە',
    'notDownloaded': 'دانەگیراوە',
    'downloading': 'دادەگیرێت…',
    'deletePackConfirm':
        'پاکێجی زمانی OCRی "{name}" ({size}) بسڕدرێتەوە؟ هەر کاتێک دەتوانیت دووبارە دایبگریتەوە.',
    'packEnglish': 'ئینگلیزی (لاتینی)',
    'packArabic': 'عەرەبی',
    'packKurdish': 'کوردیی سۆرانی (ئەلفوبێی عەرەبی)',
    'thisPage': 'ئەم پەڕەیە',
    'allPagesCount': 'هەموو پەڕەکان ({n})',
    'exportTxt': 'هەناردەی .txt',
    'extractingPageOf': 'دەرهێنانی پەڕەی {c} / {t}…',
    'ocrOnDeviceReadyNote':
        'دەرهێنانی دەقی تایبەت لەسەر ئامێرەکەت. پاکێجەکانی زمان بە شێوەی هەمیشەیی لەسەر ئامێرەکە پاشەکەوت دەکرێن.',
    'ocrPackMissingHint':
        'پاکێجی زمانەکە تەنها یەکجار دابگرە بۆ دەرهێنانی دەقی کوردیی سۆرانی و عەرەبی ڕاستەوخۆ لەسەر ئامێرەکەت.',
    'protectPdf': 'پاراستنی PDF',
    'tierLight': 'کەم',
    'tierLightDesc': 'بە ئەستەم هەستی پێدەکرێت · 180 DPI',
    'tierBalanced': 'هاوسەنگ',
    'tierBalancedDesc': 'پێشنیارکراو · 150 DPI',
    'tierHigh': 'بەرز',
    'tierHighDesc': 'پەڕگەی بچووک · 120 DPI',
    'tierMaximum': 'ئەوپەڕی',
    'tierMaximumDesc': 'بچووکترین قەبارە · 96 DPI',
    'compressingPdf': 'پەستاندنی PDF…',
    'confirmPassword': 'دڵنیابوونەوە لە وشەی نهێنی',
    'passwordsDoNotMatch': 'وشە نهێنییەکان یەک ناگرنەوە.',
    'enterPassword': 'وشەیەکی نهێنی بنووسە بۆ پاراستنی ئەم PDFە.',
    'encryptingPdf': 'شێفرەکردنی PDF…',
    'pdfProtectedWith': 'پارێزراو ({algo})',
    'recommended': 'پێشنیارکراو',
    'clearCache': 'پاککردنەوەی کاش',
    'clearCacheConfirm':
        'پەڕگە کاتییەکان و کاشی هەناردە بسڕدرێنەوە؟ بەڵگەنامە و فۆڵدەر و واژۆ و پاکێجەکانی OCR بە تەواوی پارێزراو دەمێننەوە.',
    'cacheCleared': 'کاش پاککرایەوە ({size} ئازاد کرا)',
    'cacheAlreadyEmpty': 'کاش هەر بەتاڵە.',
    'downloadCancelled': 'داگرتن هەڵوەشێنرایەوە.',
    'ocrDownloadNetworkError':
        'پەیوەندی نەبەسترا. لە پەیوەندییەکەت دڵنیابە و دووبارە هەوڵی داگرتنی ئەم پاکێجەی OCR بدەرەوە.',
    'desktopTesseractHint':
        'بۆ دەرهێنانی دەقی کوردیی سۆرانی و عەرەبی لەسەر ئامێرەکەت، Tesseract OCR لەسەر کۆمپیوتەرەکەت دابمەزرێنە.',
    'rc4AsciiPasswordHint':
        'شێفرەی RC4-128 لەسەر کۆمپیوتەر باشتر پشتگیری لە وشەی نهێنیی لاتینی/ASCII دەکات.',
    'compressedNotSmaller':
        'پەڕگە دەرچووەکە بچووکتر نییە لە بنەڕەتییەکە (ئاساییە بۆ PDFی دەقی). بژاردەی بەرز یان ئەوپەڕی تاقی بکەرەوە.',
    'idCardInstructions':
        'هەردوو ڕووی کارتی ناسنامەکە سکان یان هاوردە بکە. Scankel هەردووکیان لەسەر یەک پەڕەی A4 بە قەبارەی ستانداردی ID-1 (85.6 × 53.98 ملم) دادەنێت.',
    'deleteSignatureConfirm': 'ئەم واژۆ پاشەکەوتکراوە بسڕدرێتەوە؟',
    'signatureSaved': 'واژۆ لەسەر ئامێرەکە پاشەکەوتکرا.',
    'noBorderDetected': 'هیچ لێوارێکی ڕوون نەدۆزرایەوە — گۆشەکان بە دەستی ڕێکبخە.',
    'autoMode': 'خۆکار',
    'manualMode': 'دەستی',
    'colorWhite': 'سپی',
    'colorBlue': 'شین',
    'colorGray': 'ڕەساسی',
    'pillBg': 'پاشبنەما',
    'optionalNoteHint': 'تێبینی ئارەزوومەندانە',
    'tierOriginal': 'بنەڕەتی',
  };
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      ['en', 'ar', 'ckb'].contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      AppLocalizations(locale);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

/// Fallback MaterialLocalizations delegate so Kurdish Sorani (`ckb`) uses RTL
/// Arabic Material widget labels cleanly without crashing Flutter.
class CkbMaterialLocalizationsFallback
    extends LocalizationsDelegate<MaterialLocalizations> {
  const CkbMaterialLocalizationsFallback();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ckb';

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      GlobalMaterialLocalizations.delegate.load(const Locale('ar'));

  @override
  bool shouldReload(CkbMaterialLocalizationsFallback old) => false;
}

/// Fallback CupertinoLocalizations delegate for Kurdish Sorani (`ckb`).
class CkbCupertinoLocalizationsFallback
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const CkbCupertinoLocalizationsFallback();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ckb';

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      GlobalCupertinoLocalizations.delegate.load(const Locale('ar'));

  @override
  bool shouldReload(CkbCupertinoLocalizationsFallback old) => false;
}
