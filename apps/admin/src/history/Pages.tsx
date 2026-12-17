import { useInfiniteQuery, type QueryKey } from '@tanstack/react-query'
import type { ReactNode } from 'react'
import type { Page } from '../api/types'
import { Failure, Loading } from '../ui'

type Props<T> = {
  queryKey: QueryKey
  fetchPage: (cursor: string | undefined, signal: AbortSignal) => Promise<Page<T>>
  empty: ReactNode
  toolbar?: (completeItems: T[] | undefined) => ReactNode
  children: (items: T[]) => ReactNode
}

export function Pages<T>({ queryKey, fetchPage, empty, toolbar, children }: Props<T>) {
  const list = useInfiniteQuery({
    queryKey,
    queryFn: ({ pageParam, signal }) => fetchPage(pageParam, signal),
    initialPageParam: undefined as string | undefined,
    getNextPageParam: last => last.next_cursor,
    gcTime: 0,
  })
  const items = list.data?.pages.flatMap(page => page.items)
  return <>
    {toolbar?.(list.hasNextPage || list.error ? undefined : items)}
    {list.isPending ? <Loading /> : !items
      ? <Failure error={list.error} retry={list.refetch} />
      : items.length ? children(items) : empty}
    {items && list.error && <Failure error={list.error} />}
    {list.hasNextPage && <button className="secondary more" disabled={list.isFetching}
      onClick={() => list.fetchNextPage()}>{list.isFetchingNextPage ? 'Загрузка…' : 'Показать ещё'}</button>}
  </>
}
