#pragma once

// Pure layout/action policy, independent of the Win32 window and Flutter.
namespace NovaLinkTraySelection {
enum class View { Main, Profiles, Modes };
constexpr int kPageSize=6;
constexpr int PageCount(int count) { return count>0?(count+kPageSize-1)/kPageSize:1; }
constexpr int ActionCount(View view) { return view==View::Main?5:view==View::Profiles?9:4; }
constexpr bool Enabled(View view,int i,bool pending,bool edit,bool toggle,bool exit,
                       int count,int page) {
  if (pending || i<0 || i>=ActionCount(view)) return false;
  if (view==View::Main) {
    return i==0?edit&&count>0:i==1?edit:i==2?true:i==3?toggle:exit;
  }
  if (i==0) return true;
  if (view==View::Modes) return edit;
  if (page<0 || page>=PageCount(count)) return false;
  if (i==7) return page>0;
  if (i==8) return page+1<PageCount(count);
  return edit && page*kPageSize+i-1<count;
}
}
