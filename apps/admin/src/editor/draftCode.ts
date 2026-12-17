export function draftCode(key: string, id: string) {
  if (key !== 'dairy' && key !== 'produce') return null
  if (id.length !== 36 || !/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(id)) return null
  return 'shelfflow:preview:1:' + key + ':' + id.toLowerCase()
}
