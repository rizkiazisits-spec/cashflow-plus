import { useState, useRef, ChangeEvent, DragEvent } from 'react'
import { X, Upload, Camera, Loader2, Sparkles, AlertCircle, Check, FileText } from 'lucide-react'
import { useScanReceipt } from '@/hooks/useScanReceipt'
import Input from '@/components/ui/Input'
import InputCurrency from '@/components/ui/InputCurrency'
import { cn } from '@/lib/utils'

export const defaultCategories = {
  income: ['Pemasukan', 'Gaji', 'Bonus', 'Investasi', 'Lainnya'],
  expense: ['Kebutuhan', 'Makanan', 'Transport', 'Pengeluaran', 'Hiburan', 'Lainnya'],
}

export interface ScanResultAppliedData {
  amount: number
  date: string
  description: string
  type: 'income' | 'expense'
  category: string
}

interface ScanModalProps {
  isOpen: boolean
  onClose: () => void
  onApply: (data: ScanResultAppliedData) => Promise<void> | void
}

export default function ScanModal({ isOpen, onClose, onApply }: ScanModalProps) {
  const [selectedFile, setSelectedFile] = useState<File | null>(null)
  const [previewUrl, setPreviewUrl] = useState<string | null>(null)
  const [isDragOver, setIsDragOver] = useState<boolean>(false)
  const [isSaving, setIsSaving] = useState<boolean>(false)
  const [scanResult, setScanResult] = useState<{
    amount: number
    date: string
    description: string
  } | null>(null)

  const [selectedType, setSelectedType] = useState<'income' | 'expense'>('expense')
  const [selectedCategory, setSelectedCategory] = useState<string>('')

  const fileInputRef = useRef<HTMLInputElement>(null)
  const cameraInputRef = useRef<HTMLInputElement>(null)

  const { scanReceipt, loading, progress, statusText, error, setError } = useScanReceipt()

  if (!isOpen) return null

  const handleFileSelect = (file: File) => {
    if (!file.type.startsWith('image/')) {
      setError('Harap pilih file gambar (JPG, PNG, WebP).')
      return
    }
    setError(null)
    setScanResult(null)
    setSelectedFile(file)

    const reader = new FileReader()
    reader.onloadend = () => {
      setPreviewUrl(reader.result as string)
    }
    reader.readAsDataURL(file)
  }

  const handleInputChange = (e: ChangeEvent<HTMLInputElement>) => {
    if (e.target.files && e.target.files[0]) {
      handleFileSelect(e.target.files[0])
    }
  }

  const handleDragOver = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault()
    setIsDragOver(true)
  }

  const handleDragLeave = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault()
    setIsDragOver(false)
  }

  const handleDrop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault()
    setIsDragOver(false)
    if (e.dataTransfer.files && e.dataTransfer.files[0]) {
      handleFileSelect(e.dataTransfer.files[0])
    }
  }

  const handleStartScan = async () => {
    if (!selectedFile) return
    try {
      const result = await scanReceipt(selectedFile)
      setScanResult(result)
      setSelectedCategory('')
    } catch {
      // Error handled in hook
    }
  }

  const handleReset = () => {
    setSelectedFile(null)
    setPreviewUrl(null)
    setScanResult(null)
    setError(null)
    setSelectedType('expense')
    setSelectedCategory('')
    setIsSaving(false)
  }

  const handleTypeChange = (type: 'income' | 'expense') => {
    setSelectedType(type)
    if (!defaultCategories[type].includes(selectedCategory)) {
      setSelectedCategory('')
    }
  }

  const handleApplyResult = async () => {
    if (!scanResult) return
    if (!selectedCategory) {
      setError('Pilih tipe dan kategori terlebih dahulu')
      return
    }

    try {
      setIsSaving(true)
      console.log('[ScanModal] Sending scan result to parent:', {
        amount: scanResult.amount,
        date: scanResult.date,
        description: scanResult.description,
        type: selectedType,
        category: selectedCategory,
      })

      await onApply({
        amount: scanResult.amount,
        date: scanResult.date,
        description: scanResult.description,
        type: selectedType,
        category: selectedCategory,
      })

      handleCloseModal()
    } catch (err: unknown) {
      console.error('[ScanModal] Error applying scan result:', err)
      const msg = err instanceof Error ? err.message : 'Gagal menyimpan transaksi.'
      setError(msg)
    } finally {
      setIsSaving(false)
    }
  }

  const handleCloseModal = () => {
    handleReset()
    onClose()
  }

  const apiKeyMissing = !import.meta.env.VITE_DEEPSEEK_API_KEY
  const isCategoryValid = Boolean(selectedCategory && selectedCategory.trim() !== '')

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/60 dark:bg-black/80 backdrop-blur-sm animate-in fade-in duration-200">
      <div className="w-full max-w-lg rounded-2xl bg-white dark:bg-gray-900 p-6 shadow-2xl border border-gray-100 dark:border-gray-800 flex flex-col max-h-[90vh] overflow-y-auto">
        {/* Header */}
        <div className="flex items-center justify-between mb-4 pb-3 border-b border-gray-100 dark:border-gray-800">
          <div className="flex items-center gap-2">
            <div className="p-2 rounded-xl bg-blue-50 dark:bg-blue-900/30 text-blue-600 dark:text-blue-400">
              <Sparkles className="h-5 w-5" />
            </div>
            <div>
              <h3 className="text-lg font-bold text-gray-900 dark:text-white">Scan Struk Transaksi</h3>
              <p className="text-xs text-gray-500 dark:text-gray-400">Ekstrak otomatis detail transaksi menggunakan AI</p>
            </div>
          </div>
          <button
            type="button"
            onClick={handleCloseModal}
            className="rounded-lg p-1.5 text-gray-400 hover:text-gray-600 dark:text-gray-500 dark:hover:text-gray-300 hover:bg-gray-100 dark:hover:bg-gray-800 transition-colors"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {/* API Key Missing Alert */}
        {apiKeyMissing && (
          <div className="mb-4 p-3 rounded-xl bg-amber-50 dark:bg-amber-950/40 border border-amber-200 dark:border-amber-900/50 flex items-start gap-2.5 text-amber-800 dark:text-amber-300 text-xs">
            <AlertCircle className="h-4 w-4 shrink-0 mt-0.5" />
            <div>
              <p className="font-semibold">API Key DeepSeek Tidak Ditemukan</p>
              <p className="mt-0.5 text-amber-700 dark:text-amber-400">
                Variabel <code className="bg-amber-100 dark:bg-amber-900/60 px-1 py-0.5 rounded">VITE_DEEPSEEK_API_KEY</code> belum diatur. Anda tetap bisa mengisi transaksi secara manual.
              </p>
            </div>
          </div>
        )}

        {/* Error Alert */}
        {error && (
          <div className="mb-4 p-3 rounded-xl bg-rose-50 dark:bg-rose-950/40 border border-rose-200 dark:border-rose-900/50 flex items-start gap-2.5 text-rose-800 dark:text-rose-300 text-xs">
            <AlertCircle className="h-4 w-4 shrink-0 mt-0.5" />
            <div className="flex-1">
              <p className="font-semibold">Terjadi Kesalahan</p>
              <p className="mt-0.5 text-rose-700 dark:text-rose-400">{error}</p>
            </div>
          </div>
        )}

        {/* Body Content */}
        <div className="space-y-4">
          {!previewUrl ? (
            /* File Upload Dropzone */
            <div
              onDragOver={handleDragOver}
              onDragLeave={handleDragLeave}
              onDrop={handleDrop}
              className={`border-2 border-dashed rounded-2xl p-6 text-center transition-all flex flex-col items-center justify-center min-h-[200px] cursor-pointer ${
                isDragOver
                  ? 'border-blue-500 bg-blue-50/50 dark:bg-blue-950/20'
                  : 'border-gray-200 dark:border-gray-800 hover:border-blue-400 dark:hover:border-blue-600 bg-gray-50/50 dark:bg-gray-800/30'
              }`}
              onClick={() => fileInputRef.current?.click()}
            >
              <input
                ref={fileInputRef}
                type="file"
                accept="image/*"
                className="hidden"
                onChange={handleInputChange}
              />
              <input
                ref={cameraInputRef}
                type="file"
                accept="image/*"
                capture="environment"
                className="hidden"
                onChange={handleInputChange}
              />

              <div className="p-3 rounded-full bg-white dark:bg-gray-800 shadow-sm border border-gray-100 dark:border-gray-700 mb-3 text-blue-600 dark:text-blue-400">
                <Upload className="h-6 w-6" />
              </div>
              <p className="text-sm font-semibold text-gray-800 dark:text-gray-200">
                Tarik & Lepas gambar struk di sini
              </p>
              <p className="text-xs text-gray-500 dark:text-gray-400 mt-1 mb-4">
                Atau pilih file dari galeri atau kamera HP Anda
              </p>

              <div className="flex flex-wrap items-center justify-center gap-2" onClick={(e) => e.stopPropagation()}>
                <button
                  type="button"
                  onClick={() => fileInputRef.current?.click()}
                  className="flex items-center gap-1.5 px-3 py-1.5 text-xs font-medium rounded-lg bg-white dark:bg-gray-800 text-gray-700 dark:text-gray-300 border border-gray-200 dark:border-gray-700 hover:bg-gray-50 dark:hover:bg-gray-700 transition-colors shadow-sm"
                >
                  <FileText className="h-3.5 w-3.5 text-blue-500" />
                  Pilih Galeri
                </button>
                <button
                  type="button"
                  onClick={() => cameraInputRef.current?.click()}
                  className="flex items-center gap-1.5 px-3 py-1.5 text-xs font-medium rounded-lg bg-white dark:bg-gray-800 text-gray-700 dark:text-gray-300 border border-gray-200 dark:border-gray-700 hover:bg-gray-50 dark:hover:bg-gray-700 transition-colors shadow-sm"
                >
                  <Camera className="h-3.5 w-3.5 text-emerald-500" />
                  Kamera HP
                </button>
              </div>
            </div>
          ) : (
            /* Preview & Result Section */
            <div className="space-y-4">
              <div className="relative rounded-xl overflow-hidden border border-gray-200 dark:border-gray-800 bg-gray-950 flex items-center justify-center max-h-[220px]">
                <img
                  src={previewUrl}
                  alt="Struk preview"
                  className="object-contain max-h-[220px] w-full"
                />
                {!loading && !scanResult && (
                  <button
                    type="button"
                    onClick={handleReset}
                    className="absolute top-2 right-2 rounded-lg bg-black/60 text-white p-1.5 hover:bg-black/80 transition-colors"
                  >
                    <X className="h-4 w-4" />
                  </button>
                )}
              </div>

              {/* Progress Indicator */}
              {loading && (
                <div className="space-y-2 p-4 rounded-xl bg-blue-50/50 dark:bg-blue-950/20 border border-blue-100 dark:border-blue-900/30">
                  <div className="flex items-center justify-between text-xs font-medium text-blue-700 dark:text-blue-300">
                    <span className="flex items-center gap-2">
                      <Loader2 className="h-4 w-4 animate-spin text-blue-600 dark:text-blue-400" />
                      {statusText || 'Memproses struk...'}
                    </span>
                    <span>{progress}%</span>
                  </div>
                  <div className="w-full h-2 rounded-full bg-blue-200/60 dark:bg-blue-900/60 overflow-hidden">
                    <div
                      className="h-full bg-gradient-to-r from-blue-600 to-indigo-600 transition-all duration-300 rounded-full"
                      style={{ width: `${progress}%` }}
                    />
                  </div>
                </div>
              )}

              {/* Result Editing Form & Type/Category Selection */}
              {scanResult && (
                <div className="space-y-3 p-4 rounded-xl bg-emerald-50/50 dark:bg-emerald-950/20 border border-emerald-100 dark:border-emerald-900/30 animate-in fade-in duration-300">
                  <div className="flex items-center gap-1.5 text-emerald-800 dark:text-emerald-300 text-xs font-semibold pb-1">
                    <Check className="h-4 w-4" />
                    Hasil Ekstraksi (Dapat Diubah):
                  </div>

                  <Input
                    label="Deskripsi / Vendor"
                    value={scanResult.description}
                    onChange={(e) => setScanResult({ ...scanResult, description: e.target.value })}
                  />

                  <div className="grid grid-cols-2 gap-3">
                    <InputCurrency
                      label="Nominal"
                      value={scanResult.amount}
                      onValueChange={(val) => setScanResult({ ...scanResult, amount: val || 0 })}
                    />
                    <Input
                      label="Tanggal"
                      type="date"
                      value={scanResult.date}
                      onChange={(e) => setScanResult({ ...scanResult, date: e.target.value })}
                    />
                  </div>

                  {/* Form Tipe & Kategori */}
                  <div className="pt-2 border-t border-emerald-200/60 dark:border-emerald-900/40 space-y-3">
                    <div className="grid grid-cols-2 gap-3">
                      <div>
                        <label className="block text-xs font-medium text-gray-700 dark:text-gray-300 mb-1.5">
                          Tipe Transaksi
                        </label>
                        <div className="flex rounded-lg border border-gray-200 dark:border-gray-700 p-1 bg-white dark:bg-gray-800">
                          <button
                            type="button"
                            onClick={() => handleTypeChange('income')}
                            className={cn(
                              'flex-1 rounded-md py-1.5 text-xs font-medium transition-colors',
                              selectedType === 'income'
                                ? 'bg-emerald-100 dark:bg-emerald-900/60 text-emerald-700 dark:text-emerald-300 font-semibold'
                                : 'text-gray-500 dark:text-gray-400 hover:text-gray-700 dark:hover:text-gray-200'
                            )}
                          >
                            Pemasukan
                          </button>
                          <button
                            type="button"
                            onClick={() => handleTypeChange('expense')}
                            className={cn(
                              'flex-1 rounded-md py-1.5 text-xs font-medium transition-colors',
                              selectedType === 'expense'
                                ? 'bg-rose-100 dark:bg-rose-900/60 text-rose-700 dark:text-rose-300 font-semibold'
                                : 'text-gray-500 dark:text-gray-400 hover:text-gray-700 dark:hover:text-gray-200'
                            )}
                          >
                            Pengeluaran
                          </button>
                        </div>
                      </div>

                      <div>
                        <label className="block text-xs font-medium text-gray-700 dark:text-gray-300 mb-1.5">
                          Kategori <span className="text-rose-500">*</span>
                        </label>
                        <select
                          value={selectedCategory}
                          onChange={(e) => setSelectedCategory(e.target.value)}
                          className="w-full rounded-lg border border-gray-300 dark:border-gray-600 bg-white dark:bg-gray-800 px-3 py-2 text-xs outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-500/20 dark:text-white"
                        >
                          <option value="">Pilih kategori</option>
                          {defaultCategories[selectedType].map((cat) => (
                            <option key={cat} value={cat}>
                              {cat}
                            </option>
                          ))}
                        </select>
                      </div>
                    </div>

                    {!isCategoryValid && (
                      <p className="text-xs text-amber-600 dark:text-amber-400 font-medium">
                        * Pilih tipe dan kategori terlebih dahulu
                      </p>
                    )}
                  </div>
                </div>
              )}
            </div>
          )}
        </div>

        {/* Footer Actions */}
        <div className="flex items-center justify-end gap-3 pt-4 mt-4 border-t border-gray-100 dark:border-gray-800">
          <button
            type="button"
            onClick={handleCloseModal}
            disabled={loading || isSaving}
            className="rounded-xl px-4 py-2 text-xs font-medium text-gray-600 dark:text-gray-400 hover:bg-gray-100 dark:hover:bg-gray-800 transition-colors disabled:opacity-50"
          >
            Batal
          </button>

          {previewUrl && !scanResult && (
            <button
              type="button"
              onClick={handleStartScan}
              disabled={loading || apiKeyMissing}
              className="flex items-center gap-2 rounded-xl bg-gradient-to-r from-blue-600 to-indigo-600 px-4 py-2 text-xs font-semibold text-white shadow-lg shadow-blue-500/25 hover:shadow-blue-500/40 transition-all disabled:opacity-50"
            >
              {loading ? (
                <>
                  <Loader2 className="h-4 w-4 animate-spin" />
                  Memproses...
                </>
              ) : (
                <>
                  <Sparkles className="h-4 w-4" />
                  Proses Scan
                </>
              )}
            </button>
          )}

          {scanResult && (
            <button
              type="button"
              onClick={handleApplyResult}
              disabled={!isCategoryValid || isSaving}
              className="flex items-center gap-1.5 rounded-xl bg-emerald-600 hover:bg-emerald-700 px-4 py-2 text-xs font-semibold text-white shadow-lg shadow-emerald-500/25 transition-all disabled:opacity-50 disabled:cursor-not-allowed"
            >
              {isSaving ? (
                <>
                  <Loader2 className="h-4 w-4 animate-spin" />
                  Menyimpan...
                </>
              ) : (
                <>
                  <Check className="h-4 w-4" />
                  Gunakan Hasil Scan
                </>
              )}
            </button>
          )}
        </div>
      </div>
    </div>
  )
}
