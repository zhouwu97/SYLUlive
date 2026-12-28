import {Component, type ReactNode} from 'react';
import {Empty} from './ui';

type Props = {children: ReactNode; resetKey?: string};
type State = {failed: boolean};

export class RouteBoundary extends Component<Props, State> {
  state = {failed: false};
  static getDerivedStateFromError() { return {failed: true}; }
  componentDidUpdate(previous: Props, previousState: State) {
    // 仅在离开已显示的错误页时复位，避免切入坏查询时重复渲染。
    if (previousState.failed && previous.resetKey !== this.props.resetKey) this.setState({failed: false});
  }
  render() {
    if (this.state.failed) return <Empty title="页面加载未完成" description="请检查网络后重新加载页面。重新加载会清除本次尚未保存的页面资料。"><button className="btn" onClick={() => window.location.reload()}>重新加载页面</button></Empty>;
    return this.props.children;
  }
}
